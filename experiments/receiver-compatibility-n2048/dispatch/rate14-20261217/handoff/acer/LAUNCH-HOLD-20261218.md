# Acer R14 launch hold

The authenticated Acer H1 subset is downloaded and passes intake verification,
but the official Acer launch cannot proceed yet.

Blocking conditions:

- Acer's required N=2048 rate-1/4 H3 predecessor/input bundle is absent.
- The R14 controller/input consumer has now been generalized for externally
  pinned H3 bundles, but Acer's H3 source/sample/full export and host ACK are
  still missing.
- The active redistribution queue remains `queued_not_armed` and its source,
  real-preflight and host-ACK readiness flags are false.

Do not override the H3-to-H1 order or run a full-population controller against
Acer's H1 shard. Complete the Acer H3 export and preflight, then run H3 DARIA
before H3 IRIS, followed by the registered H1 shard, with one worker/thread.
