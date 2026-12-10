%%% Send path, pure functions: IPv6 packet -> 802.15.4 frame -> slip-radio
%%% "!S" command, with the same choices as Contiki-NG's native border
%%% router (os/services/rpl-border-router/native/border-router-mac.c).
-module(br_tx).

-export([command/4,
         frame/3,
         next_hop/1]).

-define(PAN_ID, 16#abcd).

%% packetbuf attribute numbers (Contiki-NG without TSCH, see slip_cmd)
-define(ATTR_MAC_SEQNO, 6).
-define(ATTR_MAC_ACK, 7).
-define(ATTR_FRAME_TYPE, 11).
-define(FRAME_TYPE_DATA, 1).

-define(BROADCAST, {short, 16#ffff}).

%% The "!S" command for Packet, sent by the border router BrMac.
%% Sid is the session id that comes back in "!R";
%% Seq is the 802.15.4 sequence number.
-spec command(lowpan:packet(), mac154:addr(), byte(), byte()) -> slip_cmd:cmd().
command(Packet, BrMac, Sid, Seq) ->
    {send,
     Sid,
     [{?ATTR_MAC_SEQNO, Seq},
      {?ATTR_MAC_ACK, 1},
      {?ATTR_FRAME_TYPE, ?FRAME_TYPE_DATA}],
     frame(Packet, BrMac, Seq)}.

%% 802.15.4-2006 data frame: PAN id compressed, long source,
%% broadcast without ACK request or unicast with it.
-spec frame(lowpan:packet(), mac154:addr(), byte()) -> binary().
frame(#{dst := Dst} = Packet, BrMac, Seq) ->
    NextHop = next_hop(Dst),
    mac154:encode(#{type => data,
                    security => false,
                    pending => false,
                    ack_req => NextHop =/= ?BROADCAST,
                    pan_comp => true,
                    version => 1,
                    seq => Seq,
                    dst_pan => ?PAN_ID,
                    dst => NextHop,
                    src_pan => undefined,
                    src => BrMac,
                    payload => lowpan:encode(Packet, BrMac, NextHop)}).

%% MAC address of the first hop: broadcast for multicast, otherwise
%% the long address in the destination's interface id (U/L bit flipped).
%% The source route, if any, starts at the IPv6 destination, so this
%% is right for routed packets too.
-spec next_hop(<<_:128>>) -> mac154:addr().
next_hop(<<16#ff, _/binary>>) ->
    ?BROADCAST;
next_hop(<<_Prefix:8/binary, B0, Rest:7/binary>>) ->
    {long, <<(B0 bxor 2), Rest/binary>>}.
