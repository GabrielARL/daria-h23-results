# Independent operator audit

2026-12-01, source SHA-256
`826ef45615941323aecf199fcb7c70711bdb494a66c0c4bcdb02b77bc0c26c3c`.

The signal gradient in b is -2(q+Kx), with K=K_pos-diag(vc)/2. The
Gershgorin diagonal D yields H=4D-2diag(vc), and H-4K=4(D-K_pos) is
positive semidefinite. Including exact binary attraction and frozen-dual
consensus gives the scalar numerator rho*sum(z-u)-g-beta+h*b0 and denominator
rho*degree-2*beta+h. These agree with the retained operator.

The production update owns b0, gradient and curvature before mutation; K/q
remain unchanged and Kx is recomputed after updating b/x. The bit block does
not update C, z or u. Fixed bits remain prescribed. Guards reject invalid
curvature, nonpositive denominators and nonfinite proposals. Runtime checks
separately test surrogate descent, upper-bounding and actual objective descent.

Projected KKT remains diagnostic only. A failed certificate would leave a
partial post-bit state with no increment in completed steps, followed by a
numerical-failure result. It must not be labeled a completed outer update.
The mathematical certificate does not guarantee decoding success, binary
parity feasibility or global convergence of the joint nonconvex problem.
