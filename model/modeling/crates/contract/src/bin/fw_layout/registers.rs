use super::{DERIVE, field_type, invalid};
use hw_model_schema::{
    Endian, EnumVariantSpec,
    ast::{ExpressionOp, register::LayoutPropertyKind},
    export::{
        expression::ExpressionSyntax,
        register::{self, Context},
        value::{self, Emit as _},
        view,
    },
};
use std::io::{self, Write};

pub(super) struct Registers;

/// Preserve parameterized bank offsets without making firmware count preceding entries.
#[derive(Default)]
struct Formula {
    parameters: Vec<String>,
}
impl ExpressionSyntax for Formula {
    fn parameter(&mut self, name: &str) -> String {
        if !self.parameters.iter().any(|p| p == name) {
            self.parameters.push(name.to_owned());
        }
        format!("u64::from({name})")
    }
    fn binary(&mut self, op: ExpressionOp, l: &str, r: &str) -> String {
        match op {
            ExpressionOp::Add => format!("({l} + {r})"),
            ExpressionOp::Subtract => format!("({l} - {r})"),
            ExpressionOp::Multiply => format!("({l} * {r})"),
            ExpressionOp::Maximum => format!("core::cmp::max({l}, {r})"),
            ExpressionOp::AlignUp => format!("(({l} + {r} - 1) & !({r} - 1))"),
        }
    }
}

impl value::Backend for Registers {
    type Error = io::Error;
    type Domain = register::Domain;
    type Context<'a> = Context<'a>;

    fn expression(
        &mut self,
        value: view::Expression<'_>,
        ctx: Context<'_>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let Some(property) = ctx.layout_property() else {
            return Ok(());
        };
        let name = match (property.kind(), property.owner()) {
            (LayoutPropertyKind::Extent, None) if ctx.parameters().is_empty() => "size".to_owned(),
            (LayoutPropertyKind::Offset, Some(owner)) => format!("{owner}_offset"),
            (LayoutPropertyKind::Stride, Some(owner))
                if ctx.placement().is_some_and(view::Placement::is_bank) =>
            {
                format!("{owner}_stride")
            }
            _ => return Ok(()),
        };
        if let Ok(literal) = value.evaluate(&[], &[]) {
            return writeln!(
                out,
                "    pub const {}: u32 = {literal};",
                name.to_ascii_uppercase()
            );
        }
        let mut formula = Formula::default();
        let expr = value.format(&mut formula).map_err(io::Error::other)?;
        let args = formula
            .parameters
            .iter()
            .map(|p| format!("{p}: u32"))
            .collect::<Vec<_>>()
            .join(", ");
        let body = expr
            .strip_prefix('(')
            .and_then(|e| e.strip_suffix(')'))
            .unwrap_or(&expr);
        writeln!(out, "    pub fn {name}({args}) -> u64 {{ {body} }}")
    }

    fn enumeration(
        &mut self,
        value: view::Enumeration,
        ctx: Context<'_>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let field = ctx.bit().ok_or_else(|| invalid("missing bit field"))?;
        let ty = field_type(ctx.entry_name(), field);
        super::enumeration(self, &ty, value.encoding(), &ctx, out)
    }

    fn variant(
        &mut self,
        v: &EnumVariantSpec,
        _: Context<'_>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        super::variant(v, out)
    }
}

impl register::Backend for Registers {
    fn register_map<'a>(
        &mut self,
        _: view::Map<'a>,
        ctx: Context<'a>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let name = ctx.entry_name();
        writeln!(out, "\npub struct {name};\nimpl {name} {{")?;
        self.emit_all(ctx.children(), out)?;
        writeln!(out, "}}")
    }

    fn register<'a>(
        &mut self,
        reg: view::Register<'a>,
        ctx: Context<'a>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        if reg.endian() != Endian::Little || !matches!(reg.width(), 4 | 8) {
            return Err(invalid("expected little-endian word or double word"));
        }
        let name = reg.name();
        writeln!(
            out,
            "\n{DERIVE}\npub struct {name}(pub u{});",
            reg.width() * 8
        )?;
        self.emit_all(ctx.children(), out)
    }

    fn register_field(
        &mut self,
        field: view::BitField,
        ctx: Context<'_>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let reg = ctx.register().ok_or_else(|| invalid("missing register"))?;
        if reg.width() != 4 {
            return Err(invalid("expected 32-bit register fields"));
        }
        let name = reg.name();
        let field_name = field.name();
        let shift = field.lsb();
        let mask = (1u64 << field.bit_width()) - 1;
        let mut enumeration = Vec::new();
        self.emit_all(ctx.children(), &mut enumeration)?;
        let raw = match (shift, field.bit_width()) {
            (0, 32) => "self.0".to_owned(),
            (0, _) => format!("self.0 & {mask}"),
            _ => format!("(self.0 >> {shift}) & {mask}"),
        };
        let (ty, get, set) = if enumeration.is_empty() {
            if field.bit_width() == 1 {
                (
                    "bool".to_owned(),
                    format!("{raw} != 0"),
                    "u32::from(value)".to_owned(),
                )
            } else {
                ("u32".to_owned(), raw, "value".to_owned())
            }
        } else {
            out.write_all(&enumeration)?;
            let ty = field_type(name, field_name);
            (ty.clone(), format!("{ty}({raw})"), "value.0".to_owned())
        };
        writeln!(
            out,
            "impl {name} {{\n    pub fn {field_name}(self) -> {ty} {{\n        {get}\n    }}"
        )?;
        if reg.access().writable() {
            let encoded = match (shift, field.bit_width()) {
                (0, 32) => set,
                (0, 1) if ty == "bool" => format!("(self.0 & !1) | {set}"),
                (0, _) => format!("(self.0 & !{mask}) | ({set} & {mask})"),
                _ => format!(
                    "(self.0 & !{}) | (({set} & {mask}) << {shift})",
                    mask << shift
                ),
            };
            writeln!(
                out,
                "    pub fn with_{field_name}(self, value: {ty}) -> Self {{\n        Self({encoded})\n    }}"
            )?;
        }
        writeln!(out, "}}")
    }
}
