%%% ICMPv6 (RFC 4443) decode, with RPL control messages (RFC 6550).
%%% Input is the payload of a lowpan:packet() whose next_header is 58.
%%% Decode only; the send path comes in v0.0.7.
-module(icmpv6).

-export([decode/1,
         checksum/3,
         checksum_ok/1,
         final_dst/1]).

-export_type([msg/0,
              rpl_option/0]).

-define(NH_ICMPV6, 58).

-type kind() :: echo_request
              | echo_reply
              | dis
              | dio
              | dao
              | dao_ack
              | other.

%% body depends on kind:
%%   echo_request / echo_reply : #{id, seq, data}
%%   dis                       : #{flags, options}
%%   dio                       : #{instance, version, rank, grounded,
%%                                 mop, prf, dtsn, flags, dodag_id,
%%                                 options}
%%   dao                       : #{instance, ack_req, flags, seq,
%%                                 dodag_id, options}
%%   dao_ack                   : #{instance, seq, status, dodag_id,
%%                                 options}
%%   other                     : the raw message body (binary)
-type msg() :: #{type := byte(),
                 code := byte(),
                 checksum := 0..16#ffff,
                 kind := kind(),
                 body := map() | binary()}.

-type rpl_option() :: pad1
                    | {padn, non_neg_integer()}
                    | {dodag_config, map()}
                    | {target, map()}
                    | {transit, map()}
                    | {prefix_info, map()}
                    | {byte(), binary()}.

%%% decode

-spec decode(binary()) -> {ok, msg()} | {error, malformed}.
decode(Bin) ->
    try
        {ok, do_decode(Bin)}
    catch
        error:_ ->
            {error, malformed}
    end.

do_decode(<<Type, Code, Csum:16, Body/binary>>) ->
    {Kind, Parsed} = body(Type, Code, Body),
    #{type => Type,
      code => Code,
      checksum => Csum,
      kind => Kind,
      body => Parsed}.

body(128, 0, <<Id:16, Seq:16, Data/binary>>) ->
    {echo_request, #{id => Id, seq => Seq, data => Data}};
body(129, 0, <<Id:16, Seq:16, Data/binary>>) ->
    {echo_reply, #{id => Id, seq => Seq, data => Data}};
body(155, 0, <<Flags, _Reserved, Opts/binary>>) ->
    {dis, #{flags => Flags,
            options => options(Opts)}};
body(155,
     1,
     <<Instance,
       Version,
       Rank:16,
       G:1,
       0:1,
       MOP:3,
       Prf:3,
       DTSN,
       Flags,
       _Reserved,
       DodagId:16/binary,
       Opts/binary>>) ->
    {dio, #{instance => Instance,
            version => Version,
            rank => Rank,
            grounded => G =:= 1,
            mop => MOP,
            prf => Prf,
            dtsn => DTSN,
            flags => Flags,
            dodag_id => DodagId,
            options => options(Opts)}};
body(155, 2, <<Instance, K:1, D:1, Flags:6, _Reserved, Seq, Rest/binary>>) ->
    {DodagId, Opts} = dodag_id(D, Rest),
    {dao, #{instance => Instance,
            ack_req => K =:= 1,
            flags => Flags,
            seq => Seq,
            dodag_id => DodagId,
            options => options(Opts)}};
body(155, 3, <<Instance, D:1, _:7, Seq, Status, Rest/binary>>) ->
    {DodagId, Opts} = dodag_id(D, Rest),
    {dao_ack, #{instance => Instance,
                seq => Seq,
                status => Status,
                dodag_id => DodagId,
                options => options(Opts)}};
body(Type, 0, _Short)
  when Type =:= 128;
       Type =:= 129 ->
    %% echo too short for id and seq
    error(malformed);
body(155, Code, _Short)
  when Code =< 3 ->
    %% RPL message too short for its fixed fields
    error(malformed);
body(_Type, _Code, Body) ->
    {other, Body}.

dodag_id(0, Rest) ->
    {undefined, Rest};
dodag_id(1, <<Id:16/binary, Rest/binary>>) ->
    {Id, Rest}.

%%% RPL options (RFC 6550 section 6.7)

options(<<>>) ->
    [];
options(<<0, Rest/binary>>) ->
    [pad1 | options(Rest)];
options(<<Type, Len, Value:Len/binary, Rest/binary>>) ->
    [option(Type, Value) | options(Rest)].

option(1, Value) ->
    {padn, byte_size(Value)};
option(4,
       <<_Flags:4,
         A:1,
         PCS:3,
         Doublings,
         IntMin,
         Redundancy,
         MaxRankInc:16,
         MinHopRankInc:16,
         OCP:16,
         _Reserved,
         DefLifetime,
         LifetimeUnit:16>>) ->
    {dodag_config, #{auth => A =:= 1,
                     pcs => PCS,
                     dio_int_doublings => Doublings,
                     dio_int_min => IntMin,
                     dio_redundancy => Redundancy,
                     max_rank_increase => MaxRankInc,
                     min_hop_rank_increase => MinHopRankInc,
                     ocp => OCP,
                     default_lifetime => DefLifetime,
                     lifetime_unit => LifetimeUnit}};
option(5, <<Flags, PrefixLen, Prefix/binary>>) ->
    {target, #{flags => Flags,
               prefix_len => PrefixLen,
               prefix => Prefix}};
option(6, <<E:1, Flags:7, PathControl, PathSeq, PathLifetime, Parent/binary>>) ->
    {transit, #{external => E =:= 1,
                flags => Flags,
                path_control => PathControl,
                path_seq => PathSeq,
                path_lifetime => PathLifetime,
                parent => parent(Parent)}};
option(8,
       <<PrefixLen,
         L:1,
         A:1,
         R:1,
         _:5,
         Valid:32,
         Preferred:32,
         _Reserved:32,
         Prefix:16/binary>>) ->
    {prefix_info, #{prefix_len => PrefixLen,
                    on_link => L =:= 1,
                    autonomous => A =:= 1,
                    router_addr => R =:= 1,
                    valid_lifetime => Valid,
                    preferred_lifetime => Preferred,
                    prefix => Prefix}};
option(Type, Value) ->
    {Type, Value}.

%% non-storing mode carries the parent address; storing mode does not
parent(<<>>) ->
    undefined;
parent(<<Addr:16/binary>>) ->
    Addr.

%%% checksum (RFC 4443 section 2.3, pseudo-header from RFC 8200 8.1)

%% Checksum value for Msg, as if its checksum field were zero.
%% Dst must be the final destination (see final_dst/1).
-spec checksum(<<_:128>>, <<_:128>>, binary()) -> 0..16#ffff.
checksum(Src, Dst, <<Type, Code, _Csum:16, Rest/binary>> = Msg) ->
    Len = byte_size(Msg),
    Sum = ones_sum(<<Src/binary,
                     Dst/binary,
                     Len:32,
                     0:24,
                     ?NH_ICMPV6,
                     Type,
                     Code,
                     0:16,
                     Rest/binary>>),
    (bnot Sum) band 16#ffff.

%% True when the checksum in a decoded lowpan packet is right.
-spec checksum_ok(lowpan:packet()) -> boolean().
checksum_ok(#{src := Src, payload := Msg} = Packet) ->
    Dst = final_dst(Packet),
    Len = byte_size(Msg),
    ones_sum(<<Src/binary,
               Dst/binary,
               Len:32,
               0:24,
               ?NH_ICMPV6,
               Msg/binary>>) =:= 16#ffff.

%% Destination used in the pseudo-header: the last address of an
%% RPL source routing header (RFC 6554) while segments are left,
%% otherwise the IPv6 destination.
-spec final_dst(lowpan:packet()) -> <<_:128>>.
final_dst(#{dst := Dst, ext := Ext}) ->
    case lists:keyfind(routing, 1, Ext) of
        {routing, <<3, SegLeft, _/binary>> = Srh}
          when SegLeft > 0 ->
            srh_last(Srh, Dst);
        _ ->
            Dst
    end.

%% Raw routing header from lowpan: type, segments left, then
%% CmprI:4, CmprE:4, Pad:4, Reserved:20, addresses, padding.
srh_last(<<3, _SegLeft, _CmprI:4, CmprE:4, Pad:4, _:20, Rest/binary>>, Dst) ->
    AddrLen = byte_size(Rest) - Pad,
    LastLen = 16 - CmprE,
    Last = binary:part(Rest, AddrLen - LastLen, LastLen),
    <<(binary:part(Dst, 0, CmprE))/binary, Last/binary>>.

ones_sum(Bin)
  when byte_size(Bin) rem 2 =:= 1 ->
    ones_sum(<<Bin/binary, 0>>);
ones_sum(Bin) ->
    fold(lists:sum([W || <<W:16>> <= Bin])).

fold(Sum)
  when Sum > 16#ffff ->
    fold((Sum band 16#ffff) + (Sum bsr 16));
fold(Sum) ->
    Sum.
