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
| `#{type := T}` in a pattern / `#{type => T}` as a value | `(map 'type t)`, both ways |
| `try … catch error:_ -> … end` | `(try … (catch (`` `#(error ,_ ,_) `` …)))` |
| `A bor B bor C`, `X bsl 3` | `(bor a b c)`, `(bsl x 3)` |
| `<<Fcf:16/little>>` | `(binary (fcf (size 16) little))` |
| `<<2#011:3, TF:2, R/binary>>` | `(binary (#b011 (size 3)) (tf (size 2)) (r binary))` |
| `<<A:16/binary, R/binary>>` | `(binary (a binary (size 16)) (r binary))` |
| `<<Len, Data:Len/binary, R/binary>> = R1` | `((binary len (data binary (size len)) (r binary)) r1)` in a `let*` |
| `P = <<...>>` in a clause head | `(= (binary ...) p)` |
| `case Test of true -> A; false -> B end` | `(if test a b)` |
| `when X =:= 128; X =:= 129` (either guard) | `(when (orelse (=:= x 128) (=:= x 129)))` |
| `error(malformed)` | `(error 'malformed)` |
| `T#{i := X}` (update a map) | `(map-update t 'i x)` |
| `St#{a := 1, b := 2}` | `(map-update st 'a 1 'b 2)` |
| `fun(K, V) -> … end` | `(lambda (k v) …)` |
| `lists:min([15 \| L])` | `(lists:min (cons 15 l))` |
| `[N \|\| {N, P} <- L, P =:= X]` | `(lc ((<- `` `#(,n ,p) `` (when (=:= p x)) l)) n)` |

## Plan: one step per group of modules, bottom-up along the data path

| Step | Modules | Lines (Erlang) | State |
|---|---|---|---|
| 1 | `slip_codec`, `slip_cmd`: SLIP framing and slip-radio commands | 130 | ✅ copied |
| 2 | `mac154`: 802.15.4 frames | 153 | ✅ copied |
| 3 | `lowpan`: 6LoWPAN (IPHC, NHC) | 383 | ✅ copied (3a decoding, 3b encoding) |
| 4 | `udp`, `icmpv6` | 510 | ✅ copied (4a `udp`, 4b and 4c `icmpv6`) |
| 5 | `trickle`, `rpl_srh`, `rpl_root`: RPL, pure logic | 463 | 5a ✅; 5b `rpl_root` state and restart ✅; 5c received packets next |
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

## Step 2: 802.15.4, the radio frame

Every `#(frame Frame)` from `slip_cmd` is an 802.15.4 MAC frame:
a 16-bit frame control field, a sequence number, up to two PAN ids and
two addresses, then the payload (6LoWPAN, step 3).

```mermaid
flowchart TB
    IN["#(frame bin) from slip_cmd"] --> DEC["mac154:decode/1"]
    DEC --> FCF["frame control field (16 bits, little-endian)<br/>type, security, pending, ack_req, pan_comp,<br/>dst mode, version, src mode"]
    FCF --> DP["dst PAN<br/>(if dst mode ≠ 0)"] --> DA["dst addr<br/>none / short / long"]
    DA --> SP["src PAN<br/>(only if not pan_comp)"] --> SA["src addr"]
    SA --> PL["payload → lowpan (step 3)"]
    DEC -. "reserved mode 1 or short frame" .-> ERR["#(error malformed)"]

    MAP["a frame map"] --> ENC["mac154:encode/1<br/>the same fields, in the same order"] --> OUT["bin for slip_cmd #(send …)"]
```

**Reading guide**

1. The module docstring is the frame map: read it first, it is what both
   directions are about.
2. `do_decode/1` is one `let*`: each binding takes a piece off the front
   of the binary and hands the rest to the next (`rest0` → `rest1` →
   `rest2` → `rest3` → `payload`). The only rule in it is
   `src-pan-here`: the source PAN is in the frame only when there is a
   source address and the PAN is not "compressed" (the same as the
   destination's).
3. `encode/1` is the same fields the other way: build the frame control
   field with `bor`/`bsl`, then one `binary` with the pieces in order.
4. The small tables at the end (`pan`, `addr`, `mode`, `type_atom`,
   `type_num`, `bit`) are each one clause per case. `addr` has no clause
   for mode 1 on purpose: the match fails, and `decode/1`'s `try` turns
   that into `#(error malformed)`.

In the Erlang, `mac154.erl` has the `frame()` and `addr()` types.

## Step 3a: 6LoWPAN, decoding

The 802.15.4 payload is a compressed IPv6 packet. IPHC leaves out every
field the receiver can work out (link-local prefix, addresses made from
the MAC addresses, common hop limits), and NHC does the same for the
extension headers and UDP. `decode` puts the full IPv6 header back.

```mermaid
flowchart TB
    IN["802.15.4 payload<br/>+ MAC src / dst from mac154"] --> D{"dispatch 011?"}
    D -- "no" --> E1["#(error #(unsupported_dispatch d))"]
    D -- "yes" --> F["IPHC: 2 bytes of flags<br/>TF NH HLIM · CID SAC SAM · M DAC DAM"]
    F --> C1["cid: context ids (inline if CID = 1)"]
    C1 --> C2["tf: traffic class + flow label"]
    C2 --> C3["inline_nh: next header, or 'compressed"]
    C3 --> C4["hlim: hop limit (inline, or 1 / 64 / 255)"]
    C4 --> C5["src_addr: inline, ::, or prefix + IID<br/>(IID from the MAC if elided)"]
    C5 --> C6["dst_addr: unicast as src,<br/>or compressed multicast ff02::XX etc."]
    C6 --> N{"next header compressed?"}
    N -- "extension NHC 1110" --> X["#(name raw) onto ext, loop"]
    X --> N
    N -- "UDP NHC 11110" --> U["ports + checksum →<br/>rebuilt 8-byte UDP header + data<br/>next_header 17 → udp (step 4)"]
    N -- "no: a plain next header byte" --> P["payload as is<br/>(e.g. ICMPv6 58 → icmpv6, step 4)"]
```

**Reading guide**

1. `iphc/4` is the whole decoder: the clause head unpacks the two flag
   bytes bit by bit, then one `let*` takes the inline fields off the
   front in the order RFC 6282 puts them (`r0` … `r6`). Each helper
   gets its flag and returns `#(value rest)`.
2. The flags decide each helper's clause. `hlim` is the plainest
   example: 0 means "inline byte", 1/2/3 mean "1, 64, 255, nothing
   inline".
3. Addresses are where the compression pays off. `src_addr` and
   `dst_addr` pick the case from their flags; `unicast` builds
   prefix + interface id, and `iid` makes the interface id from the MAC
   address when nothing is inline (flipping the U/L bit, which is why
   MAC `00:02:…` becomes address `…:202:…`).
4. `nhc/3` loops over compressed extension headers, collecting them raw
   in `acc`, until it reaches UDP NHC (rebuilt into a plain UDP header,
   so step 4's `udp` sees a normal datagram) or a plain next header.
5. Errors: a missing clause, `(error 'reserved)` and
   `(error 'udp_checksum_elided)` all end in `decode/4`'s `try` as
   `#(error malformed)`.

## Step 3b: 6LoWPAN, encoding

`encode` is `decode` backwards, and it makes the same choices as
Contiki-NG's `sicslowpan`, so a packet decoded from a real frame encodes
back to the same bytes. `lowpan_encode_tests.erl` checks this on every
frame in `test/captures/` (74 sent by the native border router, 81 sent
by the nodes in Cooja).

```mermaid
flowchart TB
    P["packet map + MAC src / dst"] --> E["encode/4: one let*,<br/>each enc_ helper → #(flag inline-bits)"]
    E --> T["enc_tf: traffic class + flow label<br/>(elide what is 0)"]
    E --> H["enc_hlim: 1 / 64 / 255 → no byte"]
    E --> S["enc_src / enc_dst"]
    S --> U["enc_unicast: prefix_ctx →<br/>link-local, a context, or none (inline 16 bytes)"]
    U --> I["enc_iid: the same IID as from the MAC?<br/>→ elide it; else 16 bits or 8 bytes inline"]
    S --> MC["enc_mcast: ff02::XX → 1 byte, …"]
    E --> C["enc_cid: context byte if a context is used"]
    E --> N["enc_nhc: extension headers, then UDP NHC<br/>(enc_udp_ports: 4, 8 or 16 bits per port)"]
    T & H & U & I & MC & C & N --> B["one binary:<br/>011 + flags, then the inline bits<br/>in the same order decode reads them"]
```

**Reading guide**

1. Read `encode/4` next to `iphc/4` from step 3a: the same fields, the
   same order. The `let*` gets a flag and its inline bits from each
   `enc_` helper; the final `binary` puts the flags first and the bits
   after them.
2. Each `enc_` helper is the mirror of a decoding helper: `enc_hlim` of
   `hlim`, `enc_tf` of `tf`, `enc_mcast` of `dst_addr`'s multicast
   clauses, `enc_udp_ports` of `udp_ports`. Their clauses go from the
   most compressed case to the least, so the first that fits wins.
3. `enc_iid` is the one place where the LFE differs a little: the Erlang
   matches against the already-bound `IID` in a `case`; here it is the
   guard `(when (=:= made iid))`, which says the same thing more
   plainly.
4. `enc_nhc` walks the extension headers; the last one says "next is
   compressed" only when UDP follows, which is how the decoder's `nhc`
   loop knows when to stop.

## Step 4a: UDP

After `lowpan`, a packet with `next_header` 17 carries a plain UDP
datagram: 8 bytes of header, then the data (the motes' "hello N").
`udp` reads and writes that header and its checksum.

```mermaid
flowchart LR
    subgraph IN["receiving"]
        P["lowpan packet<br/>next_header 17"] --> D["udp:decode/1<br/>ports, length, checksum, data"]
        P --> OK["udp:checksum_ok/1<br/>sum over pseudo header + datagram = #xffff?"]
    end
    subgraph OUT["sending"]
        E["udp:encode/5<br/>src dst ports data"] --> Z["datagram with checksum 0"] --> C["checksum/3"] --> W["datagram with checksum<br/>→ lowpan packet payload"]
    end
    PH["pseudo header:<br/>src (16) · final dst (16) · length (4)<br/>· 3 zero bytes · 17"]
    PH -.-> OK
    PH -.-> C
```

**Reading guide**

1. `decode/1` is one clause and a guard: the length field must equal
   8 + the data size, or the datagram is malformed.
2. The checksum covers more than the datagram: a "pseudo header" with
   the IPv6 source, the final destination, the length and next header
   17 comes first. Both `checksum/3` and `checksum_ok/1` build that same
   binary; one computes the value, the other checks that the whole sum
   comes out as `#xffff`.
3. "Final destination" matters with source routing: when the packet
   carries a routing header, the destination in the IPv6 header is only
   the next hop. `icmpv6:final_dst/1` (step 4b) finds the real one.
4. `ones_sum` and `fold` are the internet checksum: add 16-bit words,
   then fold the carries back in until the sum fits in 16 bits.

## Step 4b: ICMPv6 and RPL messages, decoding

A packet with `next_header` 58 is ICMPv6. Besides ping (echo), this is
where RPL lives: type 155 carries the four RPL control messages, and
their options carry the routing details.

```mermaid
flowchart TB
    IN["lowpan packet, next_header 58"] --> D["icmpv6:decode/1<br/>type · code · checksum · body"]
    D --> B{"body/3: type and code"}
    B -- "128 / 129" --> E["echo request / reply<br/>id, seq, data"]
    B -- "155, 0" --> DIS["DIS: a node asks for a DIO"]
    B -- "155, 1" --> DIO["DIO: the root announces the DODAG<br/>instance, version, rank, mode, dodag_id"]
    B -- "155, 2" --> DAO["DAO: a node reports its parent<br/>(K = wants an ACK, D = dodag_id inline)"]
    B -- "155, 3" --> ACK["DAO-ACK: the root's answer"]
    B -- "anything else" --> O["other: body kept raw"]
    DIS & DIO & DAO & ACK --> OPT["options/1: type-length-value list"]
    OPT --> O4["4 dodag_config<br/>(trickle and lifetime settings)"]
    OPT --> O5["5 target: the node's address"]
    OPT --> O6["6 transit: path lifetime + parent<br/>(non-storing mode)"]
    OPT --> O8["8 prefix_info: fd00::/64"]
```

**What each message means in our mesh**

| Message | From → to | Says |
|---|---|---|
| DIO | root → all (ff02::1a) | "here is the DODAG, its id is fd00::201:1:1:1, my rank is …" |
| DIS | node → all | "I have no DODAG yet, please send a DIO" |
| DAO | node → root | "my target is my address, my parent is …, keep this route for …" (target + transit) |
| DAO-ACK | root → node | "got it", status 0 |

**Reading guide**

1. `body/3` is a table: one clause per (type, code), each with the
   message's fixed fields in its binary pattern. The last three clauses
   catch messages too short for their fields (an error, so `decode/1`
   returns `#(error malformed)`) and everything else (kept raw).
2. The DIO clause is the longest pattern; read it next to RFC 6550's
   figure 14: `rank` 16 bits, then G, a zero bit, MOP 3 bits, Prf 3 bits.
3. DAO and DAO-ACK share `dodag_id/2`: the D flag decides whether 16
   bytes of DODAG id follow.
4. `options/1` walks the type-length-value list; Pad1 is the special
   case with no length byte. `option/2` has one clause per option type
   we read, and keeps any other as `#(type raw-value)`.
5. In non-storing mode (ours), the transit option carries the parent's
   address: that is how the root learns the tree, node by node.

## Step 4c: ICMPv6 encoding, checksum and the source route

`encode` is `decode` backwards: `enc_body` mirrors `body`, `enc_option`
mirrors `option`. The new part is the checksum, and the one subtle
thing in it: which destination goes into the pseudo-header.

```mermaid
flowchart TB
    M["msg map"] --> E1["encode/1<br/>type · code · 0 · enc_body"]
    E1 --> E3["encode/3 src dst<br/>put checksum/3 into bytes 3-4"]
    E1 --> B["enc_body: one clause per kind<br/>(DIO, DAO, DAO-ACK, …)"]
    B --> O["enc_options → enc_option → tlv<br/>type · length · value"]

    P["received lowpan packet"] --> OK["checksum_ok/1"]
    OK --> F["final_dst/1"]
    F --> Q{"routing header<br/>with segments left?"}
    Q -- "no" --> D["the IPv6 destination"]
    Q -- "yes" --> L["srh_last/2: the LAST address<br/>of the source route"]
```

**Why the final destination**

In non-storing mode the root sends to a node deep in the tree with a
source route. The IPv6 destination is only the first hop; the routing
header lists the rest. But the checksum is computed once, by the sender,
for the address the packet is finally for. Example, root → node 4:

| Field | Value |
|---|---|
| IPv6 destination | `fd00::202:2:2:2` (node 2, the first hop) |
| Routing header | node 3, node 4; segments left 2 |
| Final destination, used in the checksum | `fd00::204:4:4:4` |

The addresses in the routing header are compressed: all of ours start
with the same 9 bytes as the IPv6 destination (`fd00:0:0:0:02…`), so
`rpl_srh` sets `CmprE` = 9 and the last address carries only its last
7 bytes, `04 00 04 00 04 00 04`. `srh_last` puts the first 9 bytes of
the IPv6 destination in front of them, and gets `fd00::204:4:4:4` back.

**Reading guide**

1. Read `enc_body` next to `body` (step 4b): the same fields, in the
   same order; reserved bits go out as zero. The D flag of DAO and
   DAO-ACK is worked out from the data: `(bit (=/= dodag-id 'undefined))`.
2. `encode/3` builds the message with a zero checksum, computes the
   checksum over it, and puts the value in.
3. `final_dst` and `srh_last` are the only place in the stack that has
   to look inside the routing header; `rpl_srh` (step 5) builds it.

## Step 5a: the trickle timer and the source route

Two small pure modules the root uses all the time: `trickle` decides
**when** to send the next DIO, `rpl_srh` builds the **source route**
that gets a packet from the root down to a node.

```mermaid
flowchart LR
    subgraph T["trickle: when to send a DIO"]
        N["new(imin, doublings)"] --> I["interval i"]
        I --> F["fire_at: send at a random<br/>moment in [i/2, i)"]
        F --> X["next: i × 2, up to imax"]
        X --> I
        R["reset: back to imin<br/>(a multicast DIS)"] --> I
    end
    subgraph S["rpl_srh: the route down"]
        P["path (2 3 4)"] --> E["encode/1"]
        E --> D["IPv6 dst = node 2"]
        E --> H["routing header:<br/>3, 4 (compressed)"]
        H --> HO["hops/2: back to (2 3 4)"]
    end
```

**Trickle with our numbers.** The root starts with
`(trickle:new 4096 8)`: imin = 2^12 ms, 8 doublings, so
imax = 4096 × 2^8 = 1 048 576 ms, about 17.5 minutes.

| Interval | i | The DIO goes out between |
|---|---|---|
| 1st | 4.1 s | 2.0 s and 4.1 s |
| 2nd | 8.2 s | 4.1 s and 8.2 s into it |
| 3rd | 16.4 s | 8.2 s and 16.4 s into it |
| … | doubling each time | |
| 9th and after | 1048.6 s (≈ 17.5 min) | stays there |

So a freshly started root sends DIOs often (the mesh forms in the first
minute), then less and less often, until a DIS from a new node resets
it to 4.1 s. With redundancy k = 0 the root never skips a DIO.

**Reading guide**

1. `trickle` is five one-clause functions on a three-field timer; the
   caller (the root server, step 7) keeps the clock and the random
   number, so these stay pure and easy to test.
2. `rpl_srh:encode/1` takes the path below the root, e.g. node 2, 3, 4.
   The first hop becomes the IPv6 destination; the rest go into the
   header, each cut to its last (16 − cmpr) bytes. `cmpr` is how many
   leading bytes all hops share with the destination (9 for ours, as in
   step 4c's example), at most 15.
3. `pad` makes the header a multiple of 8 bytes, as IPv6 extension
   headers must be.
4. `hops/2` is the reverse: from the IPv6 destination and the header, the
   whole path back, filling the elided bytes from the destination.

## Step 5b: the RPL root, state and restart

`rpl_root` is the root's decisions as pure functions: the state goes in,
a new state (and packets to send) come out. The server around it
(step 7) owns the timer and the radio. Step 5b is the state itself and
what happens when the root starts.

```mermaid
sequenceDiagram
    participant R as rpl_root (via its server)
    participant N as nodes still in the old DODAG

    Note over R: new/2: version 240, rank 128,<br/>dodag_id fd00:: + IID from the radio's MAC
    R->>R: listen/1 (listening = true)
    R->>N: dis_packet/1: multicast DIS to ff02::1a
    N-->>R: DIOs with the version they still hold
    Note over R: (step 5c) handle_dio notes the highest version in heard
    R->>R: start/1
    alt nothing heard (a new network)
        Note over R: keep version 240
    else nodes on our version or newer
        Note over R: version = lollipop_inc(the newer of the two)<br/>dtsn = 240: a global repair
    end
    R->>N: DIOs (trickle) with the new version
    N-->>R: every node rejoins and sends a fresh DAO
```

**The restart with our numbers**

| Situation | ours | heard | start/1 gives |
|---|---|---|---|
| first start, empty network | 240 | undefined | 240 (unchanged) |
| restart, nodes still on the old DODAG | 240 | 240 | 241 |
| restart again, nodes on 241 | 240 | 241 | 242 (one past the newer) |
| version 255 goes up | 255 | | 0: from here it goes round 0 … 127 |

This is why every live run so far showed the nodes rejoining quickly
after a root restart: they see a newer version and treat it as a new
DODAG.

**Lollipop counters.** Values 128 … 255 are the "stick": a counter starts
at 240 and counts up once after a (re)start; at 255 it falls into the
"candy", the circle 0 … 127, and goes round. `lollipop_greater` compares
two values with that in mind (a window of 16), the same way as
Contiki-NG's `rpl_lollipop_greater_than`.

**Reading guide**

1. The module docstring lists the state's fields; `new/2` fills them,
   with the same values as Contiki-NG's native border router (rank 128,
   MOP 1 non-storing, trickle 2^12 ms × 2^8, route lifetime 30 × 60 s
   unless the options say otherwise, as in `start(#{default_lifetime => 3})`).
2. `listen`, `dis_packet` and `start` are the restart, in that order.
   `start` has two clauses: nothing heard, or something heard; in the
   second, two `if`s decide whether to move the version and from which
   base.
3. `dio_to`, `packet` and `iid` are used here but defined in step 5c.
