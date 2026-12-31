# Published Rust libraries

PDMA consumes the six `hw-model-*` libraries from crates.io. The workspace
[manifest](../Cargo.toml) selects the five direct dependencies. The schema
facade pins its macro crate, and [Cargo.lock](../Cargo.lock) records all six checksums. Source, release
instructions and standalone consumer fixtures are maintained in [hw-model-rs](https://github.com/shady831213/hw-model-rs).

[hw-model-schema 0.3.2](https://crates.io/crates/hw-model-schema/0.3.2)
pins [hw-model-schema-macros 0.2.2](https://crates.io/crates/hw-model-schema-macros/0.2.2).
DMA software reads the fixed discovery prefix with `DmaRegisters::hier()`
before selecting a channel through `layout.hier()`. These paths locate physical
registers. Role projections and the hardware access windows still govern access.

The [firmware workspace](../../../firmware/Cargo.toml) also resolves the
model contract for host-side ABI tests. When updating schema, refresh its
[separate lockfile](../../../firmware/Cargo.lock) and run
`cargo test --locked --manifest-path firmware/Cargo.toml` from the repository
root. Check the [generated firmware layouts](../../../firmware/README.md)
against the same schema release. The bare-metal image has no runtime schema
dependency.

PDMA uses [hw-model-pipeline 0.5.1](https://crates.io/crates/hw-model-pipeline/0.5.1).
The [reviewed source](https://github.com/shady831213/hw-model-rs/tree/hw-model-pipeline-v0.5.1/crates/hw-model-pipeline)
contains the migration guide. Bind a persistent hardware stage once with
`device(stage)`. Keep the returned device across steps and cancelled drives
if execution will resume. Use `Operation` for finite invocations.
When upgrading from 0.4, move the three associated types from `Stage<C>` to
`StagePorts` and keep `step` in `Stage<C>`. The DMA graph uses `.then()`,
`.map_err()`, `fan_in` and `fan_out` with named stages. Its connections infer
the intermediate types from those ports. DMA still owns round-robin
selection and opcode routing.

The [PDMA release record](https://github.com/shady831213/pdma/blob/3b6aa98f8a2e8eab39a024344178b93fd5fa687a/model/modeling/docs/publishing.md)
contains the review commits, archive checksums and verification for releases
before the migration, including pipeline 0.2.0 and schema 0.3.0. The
[import commit](https://github.com/shady831213/hw-model-rs/commit/933c5c71abf73effd8666d68ad444400a7729574)
identifies the source of the first patch releases from the new repository.
