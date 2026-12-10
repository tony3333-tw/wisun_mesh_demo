%%% 6LoWPAN IPHC (RFC 6282) decode and encode:
%%% IPHC header, extension header NHC, UDP NHC. No fragments yet.
%%% encode/3 makes the same choices as Contiki-NG's sicslowpan, so
%%% encode(decode(Frame)) gives back the same bytes.
-module(lowpan).

-export([decode/3,
         decode/4,
         encode/3,
         encode/4,
         default_contexts/0]).

-export_type([packet/0]).

-type ext_name() :: hop_by_hop
                  | routing
                  | fragment
                  | dest_opts
                  | mobility
                  | ipv6
                  | {ext, 0..7}.

%% Addresses are 16-byte binaries. Extension headers are returned raw.
-type packet() :: #{traffic_class := byte(),
                    flow_label := 0..16#fffff,
                    hop_limit := byte(),
                    src := <<_:128>>,
                    dst := <<_:128>>,
                    ext := [{ext_name(), binary()}],
                    next_header := byte(),
                    payload := binary()}.

%% Context 0 = fd00::/64 (Contiki-NG UIP_DS6_DEFAULT_PREFIX)
default_contexts() ->
    #{0 => <<16#fd00:16, 0:48>>}.

-spec decode(binary(), mac154:addr(), mac154:addr()) ->
          {ok, packet()} | {error, term()}.
decode(Payload, MacSrc, MacDst) ->
    decode(Payload, MacSrc, MacDst, default_contexts()).

decode(<<2#011:3, _/bitstring>> = Payload, MacSrc, MacDst, Ctx) ->
    try
        {ok, iphc(Payload, MacSrc, MacDst, Ctx)}
    catch
        error:_ ->
            {error, malformed}
    end;
decode(<<Dispatch, _/binary>>, _MacSrc, _MacDst, _Ctx) ->
    {error, {unsupported_dispatch, Dispatch}};
decode(<<>>, _MacSrc, _MacDst, _Ctx) ->
    {error, malformed}.

%%% IPHC header

iphc(<<2#011:3, TF:2, NH:1, HLIM:2,
       CID:1, SAC:1, SAM:2, M:1, DAC:1, DAM:2,
       R0/binary>>,
     MacSrc,
     MacDst,
     Ctx) ->
    {SCI, DCI, R1} = cid(CID, R0),
    {TC, FL, R2} = tf(TF, R1),
    {Next0, R3} = inline_nh(NH, R2),
    {Hop, R4} = hlim(HLIM, R3),
    {Src, R5} = src_addr(SAC, SAM, prefix(SAC, SCI, Ctx), MacSrc, R4),
    {Dst, R6} = dst_addr(M, DAC, DAM, prefix(DAC, DCI, Ctx), MacDst, R5),
    {Ext, Next, Payload} = nhc(Next0, R6, []),
    #{traffic_class => TC,
      flow_label => FL,
      hop_limit => Hop,
      src => Src,
      dst => Dst,
      ext => Ext,
      next_header => Next,
      payload => Payload}.

cid(0, R) ->
    {0, 0, R};
cid(1, <<S:4, D:4, R/binary>>) ->
    {S, D, R}.

%% inline order is ECN then DSCP; traffic class is DSCP then ECN
tf(0, <<ECN:2, DSCP:6, _:4, FL:20, R/binary>>) ->
    {(DSCP bsl 2) bor ECN, FL, R};
tf(1, <<ECN:2, _:2, FL:20, R/binary>>) ->
    {ECN, FL, R};
tf(2, <<ECN:2, DSCP:6, R/binary>>) ->
    {(DSCP bsl 2) bor ECN, 0, R};
tf(3, R) ->
    {0, 0, R}.

inline_nh(0, <<N, R/binary>>) ->
    {N, R};
inline_nh(1, R) ->
    {compressed, R}.

hlim(0, <<H, R/binary>>) ->
    {H, R};
hlim(1, R) ->
    {1, R};
hlim(2, R) ->
    {64, R};
hlim(3, R) ->
    {255, R}.

prefix(0, _N, _Ctx) ->
    <<16#fe80:16, 0:48>>;
prefix(1, N, Ctx) ->
    maps:get(N, Ctx).

%%% addresses

src_addr(0, 0, _P, _Mac, <<A:16/binary, R/binary>>) ->
    {A, R};
src_addr(1, 0, _P, _Mac, R) ->
    %% unspecified address ::
    {<<0:128>>, R};
src_addr(_AC, AM, P, Mac, R) ->
    unicast(AM, P, Mac, R).

dst_addr(0, 0, 0, _P, _Mac, <<A:16/binary, R/binary>>) ->
    {A, R};
dst_addr(0, 1, 0, _P, _Mac, _R) ->
    error(reserved);
dst_addr(0, _DAC, AM, P, Mac, R) ->
    unicast(AM, P, Mac, R);
dst_addr(1, 0, 0, _P, _Mac, <<A:16/binary, R/binary>>) ->
    {A, R};
dst_addr(1, 0, 1, _P, _Mac, <<F, B:5/binary, R/binary>>) ->
    %% ffXX::00XX:XXXX:XXXX
    {<<16#ff, F, 0:72, B/binary>>, R};
dst_addr(1, 0, 2, _P, _Mac, <<F, B:3/binary, R/binary>>) ->
    %% ffXX::00XX:XXXX
    {<<16#ff, F, 0:88, B/binary>>, R};
dst_addr(1, 0, 3, _P, _Mac, <<B, R/binary>>) ->
    %% ff02::00XX
    {<<16#ff02:16, 0:104, B>>, R}.

unicast(1, P, _Mac, <<I:8/binary, R/binary>>) ->
    {<<P/binary, I/binary>>, R};
unicast(2, P, _Mac, <<S:16, R/binary>>) ->
    {<<P/binary, 0, 0, 0, 16#ff, 16#fe, 0, S:16>>, R};
unicast(3, P, Mac, R) ->
    {<<P/binary, (iid(Mac))/binary>>, R}.

%% interface id from the MAC address (flip the U/L bit for long ones)
iid({long, <<B0, Rest:7/binary>>}) ->
    <<(B0 bxor 2), Rest/binary>>;
iid({short, S}) ->
    <<0, 0, 0, 16#ff, 16#fe, 0, S:16>>.

%%% extension header NHC (kept raw)

nhc(compressed, <<2#1110:4, EID:3, NH:1, R0/binary>>, Acc) ->
    {Next, R1} = inline_nh(NH, R0),
    <<Len, Data:Len/binary, R2/binary>> = R1,
    nhc(Next, R2, [{ext_name(EID), Data} | Acc]);
nhc(compressed, <<2#11110:5, C:1, P:2, R0/binary>>, Acc) ->
    %% UDP NHC (RFC 6282 section 4.3): rebuilt as a plain UDP header,
    %% so the payload is a whole UDP datagram (see udp:decode/1)
    {SrcPort, DstPort, R1} = udp_ports(P, R0),
    {Csum, Data} = udp_checksum(C, R1),
    Len = 8 + byte_size(Data),
    {lists:reverse(Acc),
     17,
     <<SrcPort:16, DstPort:16, Len:16, Csum:16, Data/binary>>};
nhc(Next, R, Acc)
  when is_integer(Next) ->
    {lists:reverse(Acc), Next, R}.

ext_name(0) ->
    hop_by_hop;
ext_name(1) ->
    routing;
ext_name(2) ->
    fragment;
ext_name(3) ->
    dest_opts;
ext_name(4) ->
    mobility;
ext_name(7) ->
    ipv6;
ext_name(N) ->
    {ext, N}.

%%% UDP NHC fields

udp_ports(0, <<Src:16, Dst:16, R/binary>>) ->
    {Src, Dst, R};
udp_ports(1, <<Src:16, Dst:8, R/binary>>) ->
    {Src, 16#f000 + Dst, R};
udp_ports(2, <<Src:8, Dst:16, R/binary>>) ->
    {16#f000 + Src, Dst, R};
udp_ports(3, <<Src:4, Dst:4, R/binary>>) ->
    {16#f0b0 + Src, 16#f0b0 + Dst, R}.

%% An elided checksum (C = 1) would have to be worked out from the
%% upper layer; Contiki-NG never elides it, so it is not supported.
udp_checksum(0, <<Csum:16, R/binary>>) ->
    {Csum, R};
udp_checksum(1, _R) ->
    error(udp_checksum_elided).

%%% ================================================================
%%% encode

-spec encode(packet(), mac154:addr(), mac154:addr()) -> binary().
encode(Packet, MacSrc, MacDst) ->
    encode(Packet, MacSrc, MacDst, default_contexts()).

encode(#{traffic_class := TC,
         flow_label := FL,
         hop_limit := Hop,
         src := Src,
         dst := Dst,
         ext := Ext,
         next_header := Next,
         payload := Payload},
       MacSrc,
       MacDst,
       Ctx) ->
    {TF, TFBits} = enc_tf(TC, FL),
    NH = case Ext =/= [] orelse Next =:= 17 of
             true -> 1;
             false -> 0
         end,
    NextBits = case NH of
                   0 -> <<Next>>;
                   1 -> <<>>
               end,
    {HLIM, HopBits} = enc_hlim(Hop),
    {SAC, SAM, SCI, SrcBits} = enc_src(Src, MacSrc, Ctx),
    {M, DAC, DAM, DCI, DstBits} = enc_dst(Dst, MacDst, Ctx),
    {CID, CidBits} = enc_cid(SAC, SAM, SCI, M, DAC, DCI),
    <<2#011:3, TF:2, NH:1, HLIM:2,
      CID:1, SAC:1, SAM:2, M:1, DAC:1, DAM:2,
      CidBits/binary,
      TFBits/binary,
      NextBits/binary,
      HopBits/binary,
      SrcBits/binary,
      DstBits/binary,
      (enc_nhc(Ext, Next, Payload))/binary>>.

%% traffic class is DSCP then ECN; inline order is ECN then DSCP
enc_tf(0, 0) ->
    {3, <<>>};
enc_tf(TC, 0) ->
    {2, <<(TC band 3):2, (TC bsr 2):6>>};
enc_tf(TC, FL)
  when TC bsr 2 =:= 0 ->
    {1, <<TC:2, 0:2, FL:20>>};
enc_tf(TC, FL) ->
    {0, <<(TC band 3):2, (TC bsr 2):6, 0:4, FL:20>>}.

enc_hlim(1) ->
    {1, <<>>};
enc_hlim(64) ->
    {2, <<>>};
enc_hlim(255) ->
    {3, <<>>};
enc_hlim(Hop) ->
    {0, <<Hop>>}.

%% -> {SAC, SAM, context id, inline bits}
enc_src(<<0:128>>, _Mac, _Ctx) ->
    %% unspecified address ::
    {1, 0, 0, <<>>};
enc_src(Addr, Mac, Ctx) ->
    enc_unicast(Addr, Mac, Ctx).

%% -> {M, DAC, DAM, context id, inline bits}
enc_dst(<<16#ff, _/binary>> = Addr, _Mac, _Ctx) ->
    {DAM, Bits} = enc_mcast(Addr),
    {1, 0, DAM, 0, Bits};
enc_dst(Addr, Mac, Ctx) ->
    {DAC, DAM, DCI, Bits} = enc_unicast(Addr, Mac, Ctx),
    {0, DAC, DAM, DCI, Bits}.

enc_unicast(<<Prefix:8/binary, IID:8/binary>> = Addr, Mac, Ctx) ->
    case prefix_ctx(Prefix, Ctx) of
        link_local ->
            {AM, Bits} = enc_iid(IID, Mac),
            {0, AM, 0, Bits};
        {ctx, N} ->
            {AM, Bits} = enc_iid(IID, Mac),
            {1, AM, N, Bits};
        none ->
            {0, 0, 0, Addr}
    end.

prefix_ctx(<<16#fe80:16, 0:48>>, _Ctx) ->
    link_local;
prefix_ctx(Prefix, Ctx) ->
    case lists:sort([N || {N, P} <- maps:to_list(Ctx), P =:= Prefix]) of
        [N | _] ->
            {ctx, N};
        [] ->
            none
    end.

enc_iid(IID, Mac) ->
    case iid(Mac) of
        IID ->
            {3, <<>>};
        _ ->
            enc_iid_inline(IID)
    end.

enc_iid_inline(<<0, 0, 0, 16#ff, 16#fe, 0, S:16>>) ->
    {2, <<S:16>>};
enc_iid_inline(IID) ->
    {1, IID}.

enc_mcast(<<16#ff02:16, 0:104, B>>) ->
    %% ff02::00XX
    {3, <<B>>};
enc_mcast(<<16#ff, F, 0:88, B:3/binary>>) ->
    %% ffXX::00XX:XXXX
    {2, <<F, B/binary>>};
enc_mcast(<<16#ff, F, 0:72, B:5/binary>>) ->
    %% ffXX::00XX:XXXX:XXXX
    {1, <<F, B/binary>>};
enc_mcast(Addr) ->
    {0, Addr}.

%% the context byte is sent whenever a context is used (as Contiki-NG does)
enc_cid(SAC, SAM, SCI, M, DAC, DCI) ->
    case (SAC =:= 1 andalso SAM =/= 0) orelse (M =:= 0 andalso DAC =:= 1) of
        true ->
            {1, <<SCI:4, DCI:4>>};
        false ->
            {0, <<>>}
    end.

%%% NHC: extension headers, then UDP (or the payload inline)

enc_nhc([], 17, <<SrcPort:16, DstPort:16, _Len:16, Csum:16, Data/binary>>) ->
    <<(enc_udp_ports(SrcPort, DstPort))/binary, Csum:16, Data/binary>>;
enc_nhc([], _Next, Payload) ->
    Payload;
enc_nhc([{Name, Data} | Rest], Next, Payload) ->
    {NH, Inline} = case Rest =/= [] orelse Next =:= 17 of
                       true -> {1, <<>>};
                       false -> {0, <<Next>>}
                   end,
    <<2#1110:4,
      (ext_id(Name)):3,
      NH:1,
      Inline/binary,
      (byte_size(Data)),
      Data/binary,
      (enc_nhc(Rest, Next, Payload))/binary>>.

ext_id(hop_by_hop) ->
    0;
ext_id(routing) ->
    1;
ext_id(fragment) ->
    2;
ext_id(dest_opts) ->
    3;
ext_id(mobility) ->
    4;
ext_id(ipv6) ->
    7;
ext_id({ext, N}) ->
    N.

%% UDP NHC, checksum always inline (C = 0)
enc_udp_ports(S, D)
  when S band 16#fff0 =:= 16#f0b0,
       D band 16#fff0 =:= 16#f0b0 ->
    <<2#11110:5, 0:1, 3:2, (S band 15):4, (D band 15):4>>;
enc_udp_ports(S, D)
  when D band 16#ff00 =:= 16#f000 ->
    <<2#11110:5, 0:1, 1:2, S:16, (D band 16#ff)>>;
enc_udp_ports(S, D)
  when S band 16#ff00 =:= 16#f000 ->
    <<2#11110:5, 0:1, 2:2, (S band 16#ff), D:16>>;
enc_udp_ports(S, D) ->
    <<2#11110:5, 0:1, 0:2, S:16, D:16>>.
