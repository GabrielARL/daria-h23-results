# Validation

Validated on 2026-12-02 with Julia 1.12.6 in the frozen Red H1 replay
environment. Julia, OpenBLAS, FFTW, OpenMP, MKL, BLIS, GotoBLAS, vecLib, and
NumExpr were restricted to one thread; dynamic OpenMP and MKL adjustment were
disabled.

Command:

```text
/home/gabiel/.julia/juliaup/julia-1.12.6+0.x64.linux.gnu/bin/julia
  --startup-file=no --history-file=no
  --project=/home/gabiel/Documents/GitHub/DARIA_REBECCA_IRIS/rebecca/runs/rebecca-fast-full-red-h1-curve-001-a3/frozen/environment
  work/daria-minimal-search-20261201/exact_ev_unscaled_anchor/test_exact_ev_unscaled_anchor.jl
```

Terminal result: 297/297 assertions passed.

- registered objective firewall: 10/10;
- literal expected energy and unscaled full-array anchor: 12/12;
- unscaled-anchor row solver and dense channel equations: 248/248;
- retained majorized operator and complete schedule: 27/27.

The tested source SHA-256 was
`d8a1af8b1fbcb2e7a737b8e221af841c11cd3bd58a49445b96ae478d3023b755`.
The test SHA-256 was
`62824ceac8a8cf0068b009474e49e6bcee80f68ef08ea9834d06f3d036d77971`.
The experiment-card SHA-256 was
`c64d9552c1882433906dacfb3c1aad58ca776755278b29de053dbec620f99f77`.

Authenticated reusable harness hashes at validation time:

```text
run_profile.jl          35b225f457459c7abe7446e0f66ef06796499b6e76af8d9c496bd7a798c9acec
receiver_adapter.jl     ef68aab2e83366269c2cdf51211b1f09def65c066ba3354d421ef3fa1bc7525e
run_campaign_worker.jl  2fa4b9c9c77300ff786bc4999ae595fdfa916ff6babb032acf7a6024661a3e20
campaign_controller.py  820f73c6ee202eabc8d9aef7ce90b9a062c5cb64df3b2c0708337c55a82423e6
campaign_aggregate.py   eaf4e8baec37187da6c091c93f529694ccd845adf70fdfce91170b839a18611f
cases.toml              8fa17194c5423e827858d726ebd7ad79f93003fb1c74dd4c612ca24955221469
```

No Red replay case was run by this validation. The two-repeat authenticated
anchor remains the preregistered launch gate.
