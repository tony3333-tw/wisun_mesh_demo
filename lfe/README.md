# LFE reading copy

A second copy of the Erlang code in LFE (Lisp Flavoured Erlang), for
reading: the LFE shows the shape of a module at a glance, the Erlang
under `wisun_mesh/` and `wisun_store/` stays the real code and has the
detail.

- **Read only.** Nothing here is built or tested; rebar3 never sees this
  folder. A copy is checked by reading it next to its Erlang module.
- **1:1 with the Erlang.** Same module names, same functions in the same
  order, same comments. Do not put these modules on the same code path
  as the Erlang ones: the names would clash.
- **Copied at a version.** The first line of each file names the Erlang
  file and the version it was copied from. When the Erlang changes, the
  copy is updated in the same commit, or marked as behind.
- Type specs (`-spec`, `-type`) are not copied; where they help, the
  docstring says what a value looks like.

## Style: Robert Virding's, as in LFE's own `src/cl.lfe`

- A `;;; File` / `;;; Purpose` header, `;;;` banners between sections,
  `;;` for notes.
- A docstring in `defmodule` and in each exported `defun`: first line
  the arguments (`"frame state"`), then what it does.
- Clause heads in square brackets: `([pattern ...] body)`.
- Tuples as backquote patterns and values: `` `#(mac ,mac) ``.
- Short clauses on one line, closing parens stacked at the end.
- Names: the Erlang module and function names stay as they are (1:1);
  new local names use hyphens (`attr-bin`).

## How the Erlang reads in LFE

| Erlang | LFE here |
|---|---|
| `-define(END, 16#C0).` / `?END` | `(defmacro END () #xC0)` / `(END)`; in a binary segment `((END))` |
| `-record(dec, {acc = <<>>, esc = false}).` | `(defrecord dec (acc #b()) (esc 'false))` |
| `#dec{}` / `#dec{acc = A}` | `(make-dec)` / `(make-dec acc a)` |
| `#dec{acc = A}` in a pattern | `(match-dec acc a)` |
| `State#dec{esc = true}` | `(update-dec state esc 'true)` |
| `<<?END, Rest/binary>>` | `(binary ((END)) (rest binary))` |
| `<<"!M", Mac:8/binary>>` | `(binary #\! #\M (mac binary (size 8)))` |
| `<<Type:16>>` | `(binary (type (size 16)))` |
| `<< <<(f(B))/binary>> \|\| <<B>> <= Bin >>` | `(bc ((<= (binary b) bin)) (binary ((f b) binary)))` |
| `{ok, X}` (pattern or value) | `` `#(ok ,x) `` |
| `f(X) when is_binary(X) -> …` | `([x] (when (is_binary x)) …)` |
| `[H \| T]` | `(cons h t)` |

## Plan: one step per group of modules, bottom-up along the data path

| Step | Modules | Lines (Erlang) | State |
|---|---|---|---|
| 1 | `slip_codec`, `slip_cmd`: SLIP framing and slip-radio commands | 130 | ✅ copied |
| 2 | `mac154`: 802.15.4 frames | 153 | |
| 3 | `lowpan`: 6LoWPAN (IPHC, NHC) | 383 | |
| 4 | `udp`, `icmpv6` | 510 | |
| 5 | `trickle`, `rpl_srh`, `rpl_root`: RPL, pure logic | 463 | |
| 6 | `br_tx`, `slip_link`, `br_radio`, `br_udp`: the processes | 369 | |
| 7 | `node_registry`, `rpl_root_server` | 479 | |
| 8 | `wisun_mqtt`, `wisun_mesh_app`, `wisun_mesh_sup` | 377 | |
| 9 | the `*_live` helpers of wisun_mesh | 434 | |
| 10 | `wisun_store.hrl`, `wisun_store_db` | 238 | |
| 11 | `wisun_store`, `wisun_web`, `wisun_store_live` | 331 | |
| 12 | `wisun_web_html` | 386 | |

## Step 1: SLIP, the bottom of the stack

Bytes from the slip-radio's TCP socket (Cooja's Serial Socket, port
60001) arrive in chunks of any size. `slip_codec` cuts them into frames;
`slip_cmd` says what each frame is.

```mermaid
flowchart LR
    TCP["TCP 60001<br/>byte chunks"] --> DEC["slip_codec:decode/2<br/>(state carried between chunks)"]
    DEC -- "frames" --> CMD["slip_cmd:decode/1"]
    CMD -- "#(mac Mac)" --> MAC["the radio's MAC<br/>(answer to ?M)"]
    CMD -- "#(sent Id Status Tx)" --> ACK["result of a send"]
    CMD -- "#(frame Frame)" --> F154["an 802.15.4 frame<br/>→ mac154 (step 2)"]

    OUT["a frame to send"] --> ENC1["slip_cmd:encode/1<br/>#(send Id Attrs Frame) → !S…"]
    ENC1 --> ENC2["slip_codec:encode/1<br/>END + escaped + END"]
    ENC2 --> TCP2["TCP 60001"]
```

**Reading guide**

1. `slip_codec:decode/3` is the whole decoder: six clauses, read top to
   bottom. The record `dec` holds what is collected so far (`acc`) and
   whether the last byte was `ESC` (`esc`). The order of the clauses is
   the logic: after an `ESC`, the next byte is taken as escaped before
   anything else is looked at.
2. `encode/1` is one binary comprehension plus the two `END` bytes.
3. `slip_cmd` is two tables, `decode` and `encode`, one clause per
   command, mirror images of each other; the module comment lists them.
   Only `!S` has a variable part, read by `attrs/1,3`.

In the Erlang, look at `slip_codec.erl` for the types (`state()` is
opaque: only `new/0` and `decode/2` touch it).
