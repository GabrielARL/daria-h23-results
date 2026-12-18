# Acer R14 launch hold

The authenticated Acer H1 subset is downloaded and passes intake verification,
but the official Acer launch cannot proceed yet.

Blocking conditions:

- Acer's required N=2048 rate-1/4 H3 predecessor/input bundle is absent.
- The published `r14_controller.py` is currently scoped to BIIA H2 and rejects
  Acer's H1/H3 ownership.
- The active redistribution queue remains `queued_not_armed` and its source,
  real-preflight and host-ACK readiness flags are false.

Do not override the H3-to-H1 order or run the H2 controller against Acer's H1
subset. Complete Acer H3 support and preflight, then run DARIA before IRIS
with the registered one-worker/one-thread configuration.
