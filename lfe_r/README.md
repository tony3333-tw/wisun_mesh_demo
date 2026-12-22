# LFE reading copy, record version

The same modules as `lfe/`, but with **records instead of maps**, for
reading: a record names all its fields in one place (`include/`), and
a pattern like `(match-frame type type seq seq)` says at once which
record it is.

- **Read only**, like `lfe/`: nothing here is built.
- **A variant, not a copy.** The real Erlang code and `lfe/` use maps;
  this folder shows how the same modules read with records. Function
  names, clauses and their order stay as in `lfe/`, so the two can be
  read side by side; only the map parts change.
- **Only modules with maps** get a file here. `slip_codec` already uses
  a record and `slip_cmd` uses neither: read them in `lfe/`.
- **Records shared between modules** are in `wisun_mesh/include/`, one
  file per owning module (as `wisun_store.hrl` in the real code).

## Map → record

| `lfe/` (map) | `lfe_r/` (record) |
|---|---|
| `(map 'type t 'seq s)` as a pattern | `(match-frame type t seq s)` |
| `(map 'type t 'seq s)` as a value | `(make-frame type t seq s)` |
| `(maps:get 'seq m)` | `(frame-seq f)` |
| `(maps:put 'seq 5 m)` | `(update-frame f seq 5)` |
| the docstring lists the keys | `include/<module>.lfe` lists the fields, with defaults and comments |

## Modules

| Step | Module | Record(s) | State |
|---|---|---|---|
| 2 | `mac154` | `frame` | ✅ sample |
| 3 | `lowpan` | `packet` | |
| 4a | `udp` | `datagram` | |
| 4b, 4c | `icmpv6` | `icmp`, one record per message body, one per RPL option | |
