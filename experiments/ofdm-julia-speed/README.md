# Julia speed transfers for OFDM receivers

This package transfers implementation improvements from
[the single-carrier receivers](../single-carrier/README.md) to the original
OFDM geometry. Floating-point precision, arithmetic order, receiver objectives,
iteration budgets and acceptance rules stay with each native implementation.
The historical source archives and experiment publishers are independent.

The receiver directories contain their own overlays, reference loaders,
equivalence checks and bounded timing scripts:

| Receiver | Directory |
| --- | --- |
| IRIS-BP ICI fit, likelihood and complete candidate | [Code and validation](iris/README.md) |
| DARIA channel, objective and sparse bit workspaces | [Code and validation](daria/README.md) |
| REBECCA fast-full messages and shared channel workspaces | [Code and validation](rebecca/README.md) |

Prepare the shared numerical runtime from the repository's pinned Git objects:

```sh
python3 ../single-carrier/prepare_sources.py
python3.11 ../receiver-compatibility-n1024/prepare_sources.py
julia --project=../single-carrier ../single-carrier/setup.jl
```

The second loader prepares the existing pinned REBECCA frontend closure.
Use Julia 1.12.6 and the single-carrier project environment for these checks.
From the repository root, run all suites sequentially with:

```sh
bash experiments/test_receiver_speed.sh
```

The script uses `python3.11` and `julia` by default; override `PYTHON_BIN` or
`JULIA_BIN` for a different installation. Python 3.11+ is required by the
existing compatibility source loader.

These changes reuse the actual OFDM active-bin and neighbor maps. Single-carrier
causal FIR indices are not used to construct OFDM incidence. The numerical
checks compare each changed operation with its native implementation before
timing it. Synthetic fixtures and kernel timings do not establish a BER curve
or a common-population receiver speed ranking.

The [aggregate validation receipt](validation.json) records 12,361 passing
assertions, source inventories and log hashes across the single-carrier and
OFDM suites. The OFDM totals are 2,372 for IRIS, 750 for DARIA and 111 for
REBECCA. The single-carrier suite contributes 9,095; a further 33 checks verify
archived REBECCA source closures. REBECCA's final equivalence run retains the
native five-second deadline and checks observer compatibility.

Each receiver README links its paired benchmark receipt and states its timing
boundary. Other REBECCA receiver variants retain their existing implementation;
this package makes no new speed claim for their distinct operators.
