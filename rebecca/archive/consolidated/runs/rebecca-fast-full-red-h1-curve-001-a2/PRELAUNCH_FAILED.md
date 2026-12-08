# Prelaunch failure

This immutable `-a2` package was stopped before any scientific BER case ran.
Its source closure passed, but the repeated three-layout preflight called the
dynamically loaded replay support across a Julia 1.12 world-age boundary.

The preflight wrapper was corrected to enter each layout through
`Base.invokelatest`, matching the already established scientific-worker
boundary. The `FIX-FAST-FULLC-01` receiver source was not changed. This package
is retained for forensic inspection and must not be launched or resumed.
