# Bundled runtime provenance

The package contains the official 64-bit Windows Julia 1.12.6 distribution
from:

`https://julialang-s3.julialang.org/bin/winnt/x64/1.12/julia-1.12.6-win64.zip`

Archive SHA-256:

`a63d991976e6893f508c512e3dc7bca1836c1a1f6ad1f3e4aedec159b6733e89`

This matches the official Julia 1.12.6 checksum list. The package also
contains the official Python 3.11.9 embeddable 64-bit Windows distribution
from:

`https://www.python.org/ftp/python/3.11.9/python-3.11.9-embed-amd64.zip`

Downloaded archive SHA-256:

`009d6bf7e3b2ddca3d784fa09f90fe54336d5b60f0e0f305c37f400bf83cfd3b`

The Julia depot was instantiated for the `x86_64-w64-mingw32` target from the
frozen H2 `Project.toml` and `Manifest.toml`. Only package sources and Windows
artifacts are shipped; machine-local compiled caches are created on first use.
Julia's license is `runtime\julia\LICENSE.md`; Python's license is
`runtime\python\LICENSE.txt`.
