# Published Rust libraries

PDMA consumes the six `hw-model-*` libraries from crates.io. The workspace
[manifest](../Cargo.toml) selects the five direct dependencies. The schema
facade pins its macro crate, and [Cargo.lock](../Cargo.lock) records all six checksums. Source, release
instructions and standalone consumer fixtures are maintained in [hw-model-rs](https://github.com/shady831213/hw-model-rs).

PDMA uses [hw-model-pipeline 0.4.1](https://crates.io/crates/hw-model-pipeline/0.4.1).
The [reviewed source](https://github.com/shady831213/hw-model-rs/tree/hw-model-pipeline-v0.4.1/crates/hw-model-pipeline)
contains the migration guide. Bind a persistent hardware stage once with
`device(stage)`. Keep the returned device across steps and cancelled drives
if execution will resume. Use `Operation` for finite invocations.
The DMA graph uses `then`, `fan_in`, `fan_out` and `map_error` to assemble
named stages without fixing the lifetime of each step's execution context.
The DMA owns round-robin selection and opcode routing.

The [PDMA release record](https://github.com/shady831213/pdma/blob/3b6aa98f8a2e8eab39a024344178b93fd5fa687a/model/modeling/docs/publishing.md)
contains the review commits, archive checksums and verification for releases
before the migration, including pipeline 0.2.0 and schema 0.3.0. The
[import commit](https://github.com/shady831213/hw-model-rs/commit/933c5c71abf73effd8666d68ad444400a7729574)
identifies the source of the first patch releases from the new repository.
