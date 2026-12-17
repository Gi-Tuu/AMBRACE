# Optional BM25 kernel

This crate is an explicit development trial. The application, installers and deployment
scripts keep their Python default and do not build or load this crate automatically.

Build with `cargo build --release --locked --target-dir <external-directory>` in this
directory, using a Rust toolchain and the platform linker. The cdylib must be exposed as
`_ambrace_bm25.pyd` on Windows or the corresponding Python extension suffix on Linux
in a separate directory on `PYTHONPATH`. Keep all binaries outside the source tree.

`app.memory.bm25_native_trial.BM25TrialIndex` explicitly accepts an existing index entry
and tokenized queries. It retains the Python scorer for fallback. No extension is needed
for ordinary installation or operation. Crate dependency versions are fixed by Cargo.lock;
their license texts are listed in the repository's third-party notices and manifest.
