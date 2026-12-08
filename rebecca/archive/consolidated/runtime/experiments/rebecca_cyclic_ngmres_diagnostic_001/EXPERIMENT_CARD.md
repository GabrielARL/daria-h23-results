# R3-REBECCA-CYCLIC-NGMRES-DIAGNOSTIC-001

attempt ID: `R3-REBECCA-CYCLIC-NGMRES-DIAGNOSTIC-001`

mechanism fingerprint: Route 3, with the unchanged temperature-one pure-Bethe
beliefs, conditioned even-parity check support, bit--check marginal
multipliers, and convex CCCP touching bound.  Inside one bound, one complete
exact cyclic bit-block coordinate sweep is the nonlinear preconditioner.  A
depth-five nonlinear-GMRES subspace step then combines the current
preconditioned point with retained multiplier/gradient pairs.  Every accepted
subspace point must pass the exact analytic parity-dual Armijo guard, and the
legacy enumerated-pattern evaluator remains the final feasibility and
objective oracle.  No BP, min-sum, decoder derivative, word oracle, list, or
fallback decoder is used.

protocol fingerprint: development is restricted to deterministic small and
synthetic graphs.  Exactness is checked on the retained six-bit signed-parity
test graph against analytic Newton.  The preregistered speed diagnostic is a
deterministic regular `(3,6)` graph with 96 bits and 48 checks: each check
`c=0:47` contains group-one offsets `(0,7,19)` and group-two offsets
`(0,11,23)`, modulo 48.  Fields, initial multipliers, parity signs, and
quadratic diagonals are generated from a fixed `MersenneTwister(20261126)`.
In call order, the bit fields are `4*randn(rng,96)`, the nonnegative
quadratic diagonals are `5*rand(rng,96)`, and the initial multipliers are
`2*randn(rng,288)`.
Both cyclic coordinate and cyclic N-GMRES use the same initial state and
`1e-8` gradient tolerance after compilation warm-up, on one Julia thread.
This diagnostic does not read a Red waveform, decode a frame, or authorize a
campaign.

closest retained attempt: `R3-REBECCA-EXACT-COORD-SPEED-001`,
`R3-REBECCA-KKT-AA-SPEED-001`, and
`R3-REBECCA-FAST-LBFGS-SPEED-001`.

only causal difference: unlike the rejected Anderson attempt, the accelerated
map is a full exact Gauss--Seidel coordinate sweep rather than the
simultaneous KKT map.  Unlike the rejected pure-coordinate attempt, the
ordered sweep is followed by an objective-safeguarded N-GMRES subspace step.
Unlike fast L-BFGS, every iteration is nonlinearly preconditioned by an exact
coordinate sweep.

blocking observation addressed: the simultaneous KKT map retained a
`1.46e-4` marginal residual after 80 maps, while exact cyclic coordinate
updates converged too slowly and fast L-BFGS retained a `1.01e-2` residual
after 80 iterations.  The hypothesis is that the ordered sweep removes the
slow local modes before the Krylov-like subspace extrapolation.

predicted diagnostic change: on the fixed 96-bit synthetic graph, cyclic
N-GMRES reaches the same dual optimum and `1e-8` residual as analytic Newton
with fewer complete coordinate sweeps and lower warmed wall time than the
unaccelerated coordinate solver.

anchor case and matched baseline: fixed synthetic `(3,6)`, 96-bit tangent;
matched baseline is `coordinate_sp_bound!` from the identical initial
multipliers and tangent data.  Analytic Newton supplies only the numerical
solution oracle.

iteration and runtime budgets: at most 2,000 complete sweeps for either
coordinate method and 30 seconds per small/synthetic call.  N-GMRES history is
fixed at five and line search at most 20 halvings.  No authenticated Red call
is permitted under this diagnostic.

correctness, parity, and consistency gates: final enumerated-pattern gradient
at most `1e-8`; dual value and bit means agree with analytic Newton within the
registered test tolerances; every retained objective value is nonincreasing;
all hidden-decoder counters remain zero; and centered as well as ordinary
dual arithmetic passes.

stop rule after failure: if exactness, monotonicity, or the final pattern
oracle fails, stop.  If the fixed synthetic diagnostic does not reduce both
complete sweeps and warmed elapsed time versus pure cyclic coordinate, retain
the prototype as a negative diagnostic and do not run Red or increase the
budget post hoc.
