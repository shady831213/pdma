use super::{DERIVE, field_type, invalid};
use hw_model_schema::{
    Endian, EnumVariantSpec, ScalarKind,
    export::{
        Kind, Visit,
        record::{self, Context},
        value::{self, Emit as _},
        view,
    },
};
use std::io::{self, Write};

/// Field order is shared by the value declaration, decoder and encoder.
#[derive(Default)]
pub(super) struct Records {
    fields: Vec<Field>,
}

struct Field {
    name: &'static str,
    index: usize,
    words: usize,
    ty: String,
    encoding: Encoding,
}

enum Encoding {
    Word,
    Pair,
    Enum,
    Record,
}

impl Records {
    fn member(&mut self, ctx: &Context<'_>, ty: &str, encoding: Encoding) -> io::Result<()> {
        let field = ctx.field().ok_or_else(|| invalid("missing record field"))?;
        if field.endian() != Endian::Little
            || !field.offset().is_multiple_of(4)
            || !field.width().is_multiple_of(4)
        {
            return Err(invalid("expected whole little-endian words"));
        }
        self.fields.push(Field {
            name: field.name(),
            index: field.offset() / 4,
            words: field.width() / 4,
            ty: ty.to_owned(),
            encoding,
        });
        Ok(())
    }
}

impl value::Backend for Records {
    type Error = io::Error;
    type Domain = record::Domain;
    type Context<'a> = Context<'a>;

    fn scalar(
        &mut self,
        scalar: view::Scalar,
        ctx: Context<'_>,
        _: &mut dyn Write,
    ) -> io::Result<()> {
        match scalar.scalar() {
            ScalarKind::U32 => self.member(&ctx, "u32", Encoding::Word),
            ScalarKind::U64 => self.member(&ctx, "u64", Encoding::Pair),
            _ => Err(invalid("subword control field")),
        }
    }

    fn enumeration(
        &mut self,
        value: view::Enumeration,
        ctx: Context<'_>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let field = ctx.field().ok_or_else(|| invalid("expected inline enum"))?;
        let ty = field_type(ctx.entry_name(), field.name());
        super::enumeration(self, &ty, value.encoding(), &ctx, out)?;
        self.member(&ctx, &ty, Encoding::Enum)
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

impl record::Backend for Records {
    fn reference<'a>(
        &mut self,
        _: view::Reference<'a>,
        target: Visit<Context<'a>>,
        ctx: Context<'a>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        match target.kind() {
            Kind::Record => self.member(&ctx, target.definition_name(), Encoding::Record),
            Kind::Enum => self.emit(target, out),
            _ => Err(invalid("unsupported control record reference")),
        }
    }

    fn record<'a>(
        &mut self,
        value: view::Record<'a>,
        ctx: Context<'a>,
        out: &mut dyn Write,
    ) -> io::Result<()> {
        let spec = value.spec();
        if value.endian() != Endian::Little || !spec.size().is_multiple_of(4) {
            return Err(invalid("expected a whole-word control record"));
        }
        self.fields.clear();
        self.emit_all(ctx.children(), out)?;
        let name = spec.name();
        writeln!(out, "\n{DERIVE}\npub struct {name} {{")?;
        for f in &self.fields {
            writeln!(out, "    pub {}: {},", f.name, f.ty)?;
        }
        writeln!(out, "}}\nimpl {name} {{")?;
        writeln!(out, "    pub const SIZE: u32 = {};", spec.size())?;
        writeln!(out, "    pub const ALIGN: u32 = {};", spec.alignment())?;
        for f in &self.fields {
            writeln!(
                out,
                "    pub const {}_OFFSET: u32 = {};",
                f.name.to_ascii_uppercase(),
                f.index * 4
            )?;
        }
        codec(out, spec.size() / 4, &self.fields)?;
        writeln!(out, "}}")
    }
}

fn codec(out: &mut dyn Write, count: usize, fields: &[Field]) -> io::Result<()> {
    let mut input = vec!["_".to_owned(); count];
    let mut output = vec!["0".to_owned(); count];
    let mut decoded = Vec::new();
    writeln!(out, "    pub fn into_words(self) -> [u32; {count}] {{")?;
    for f in fields {
        let Field {
            name,
            ty,
            index,
            words,
            ..
        } = f;
        let range = *index..index + words;
        let names = range.clone().map(|i| format!("w{i}")).collect::<Vec<_>>();
        let ids = names.join(", ");
        let low = format!("w{index}");
        let (read, write) = match f.encoding {
            Encoding::Word => (low, vec![format!("self.{name}")]),
            Encoding::Enum => (format!("{ty}({low})"), vec![format!("self.{name}.0")]),
            Encoding::Pair => (
                format!("u64::from({low}) | (u64::from(w{}) << 32)", index + 1),
                vec![
                    format!("self.{name} as u32"),
                    format!("(self.{name} >> 32) as u32"),
                ],
            ),
            Encoding::Record => {
                writeln!(out, "        let [{ids}] = self.{name}.into_words();")?;
                (format!("{ty}::from_words([{ids}])"), names.clone())
            }
        };
        if write.len() != *words {
            return Err(invalid("field does not fit its declared storage"));
        }
        input
            .get_mut(range.clone())
            .ok_or_else(|| invalid("input exceeds record"))?
            .clone_from_slice(&names);
        output
            .get_mut(range)
            .ok_or_else(|| invalid("output exceeds record"))?
            .clone_from_slice(&write);
        decoded.push(format!("            {name}: {read},"));
    }
    writeln!(out, "[{}] }}", output.join(", "))?;
    writeln!(out, "pub fn from_words(words: [u32; {count}]) -> Self {{")?;
    writeln!(out, "let [{}] = words; Self {{", input.join(", "))?;
    writeln!(out, "{} }} }}", decoded.join("\n"))
}
