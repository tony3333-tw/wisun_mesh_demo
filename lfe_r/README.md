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

## When a record, when a map

A **record** for a thing with fixed, named fields: a frame, a packet, a
datagram. The include file lists every field once, with its default and
a comment, and every pattern says which record it is.

A **map** stays where the data is a lookup table whose keys are not
known in advance: `lowpan`'s contexts (context id → prefix, as many as
the network uses) stay a map in `lfe_r/` too.

Small tagged tuples stay tuples: an address is `#(short a)` or
`#(long a)`, a result is `#(ok x)`.

A record **is** a tagged tuple: `(make-transit …)` is a tuple whose
first element is `transit`. So where the map version writes an RPL
option as `#(transit map)`, the record version writes just the
`transit` record, and `enc_option` matches `(match-transit …)`
directly. The field comments in `include/icmpv6.lfe` also carry what
the values mean in our mesh (MOP 1 = non-storing, a transit path
lifetime of 0 = remove the route, and so on).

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
| 2 | `mac154` | `frame` | ✅ |
| 3 | `lowpan` | `packet` (contexts stay a map) | ✅ |
| 4a | `udp` | `datagram`; `checksum_ok/1` takes a `packet` | ✅ |
| 4b, 4c | `icmpv6` | `icmp`; bodies `echo` `dis` `dio` `dao` `dao_ack`; options `dodag_config` `target` `transit` `prefix_info` | ✅ |
| 5a | `trickle` | `trickle` (`rpl_srh` has no map: read it in `lfe/`) | ✅ |
