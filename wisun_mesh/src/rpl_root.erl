%%% RPL root (RFC 6550, non-storing mode), pure functions on a state
%%% value: no process, no timer, no radio. rpl_root's caller sends the
%%% packets it returns and runs the trickle timer (v0.1.0c).
%%% Values and choices follow Contiki-NG's native border router, as
%%% seen in test/captures/br_cooja_ref.pcap.
-module(rpl_root).

-export([new/1,
         dio_packet/1,
         handle/2,
         route/2,
         parents/1,
         dodag_id/1]).

-export_type([state/0,
              action/0]).

-define(ALL_RPL_NODES, <<16#ff02:16, 0:104, 16#1a>>).
-define(PREFIX, <<16#fd00:16, 0:48>>).
-define(MAX_DEPTH, 64).

-type addr() :: <<_:128>>.

-type state() :: #{dodag_id := addr(),
                   link_local := addr(),
                   instance := byte(),
                   version := byte(),
                   dtsn := byte(),
                   rank := 0..16#ffff,
                   options := [icmpv6:rpl_option()],
                   parents := #{addr() => addr()}}.

-type action() :: {send, lowpan:packet()}
                | reset_trickle.

%% BrMac is the radio's MAC address: the root's addresses come from it.
-spec new(mac154:addr()) -> state().
new({long, Mac}) ->
    IID = iid(Mac),
    #{dodag_id => <<?PREFIX/binary, IID/binary>>,
      link_local => <<16#fe80:16, 0:48, IID/binary>>,
      instance => 0,
      version => 240,
      dtsn => 240,
      rank => 128,
      options => [{dodag_config,
                   #{auth => false,
                     pcs => 0,
                     dio_int_doublings => 8,
                     dio_int_min => 12,
                     dio_redundancy => 0,
                     max_rank_increase => 1024,
                     min_hop_rank_increase => 128,
                     ocp => 1,
                     default_lifetime => 30,
                     lifetime_unit => 60}},
                  {prefix_info,
                   #{prefix_len => 64,
                     on_link => false,
                     autonomous => true,
                     router_addr => false,
                     valid_lifetime => 16#ffffffff,
                     preferred_lifetime => 16#ffffffff,
                     prefix => <<?PREFIX/binary, 0:64>>}}],
      parents => #{}}.

-spec dodag_id(state()) -> addr().
dodag_id(#{dodag_id := Id}) ->
    Id.

%% Target => parent, as learnt from DAOs
-spec parents(state()) -> #{addr() => addr()}.
parents(#{parents := Parents}) ->
    Parents.

%% The root DIO to all RPL nodes (ff02::1a)
-spec dio_packet(state()) -> lowpan:packet().
dio_packet(St) ->
    dio_to(?ALL_RPL_NODES, St).

%% One received packet in, actions out
-spec handle(lowpan:packet(), state()) -> {[action()], state()}.
handle(#{next_header := 58, payload := Payload} = Packet, St) ->
    case icmpv6:decode(Payload) of
        {ok, #{kind := dis}} ->
            handle_dis(Packet, St);
        {ok, #{kind := dao, body := Dao}} ->
            handle_dao(Dao, St);
        _ ->
            {[], St}
    end;
handle(_Packet, St) ->
    {[], St}.

%% Path from the root's child down to Dst, for rpl_srh:encode/1
-spec route(addr(), state()) -> {ok, [addr(), ...]} | error.
route(Dst, #{dodag_id := Root, parents := Parents}) ->
    walk(Dst, Root, Parents, [], ?MAX_DEPTH).

%%% DIS

handle_dis(#{dst := <<16#ff, _/binary>>}, St) ->
    %% multicast DIS: answer through the trickle timer
    {[reset_trickle], St};
handle_dis(#{src := Src}, St) ->
    %% unicast DIS: answer the sender directly
    {[{send, dio_to(Src, St)}], St}.

%%% DAO

handle_dao(#{options := Opts} = Dao, St) ->
    case dao_route(Opts) of
        {ok, Target, Parent, Lifetime} ->
            St1 = learn(Target, Parent, Lifetime, St),
            {dao_ack(Target, Dao, St1), St1};
        error ->
            {[], St}
    end.

%% non-storing DAO: one target (/128) and its parent in the transit option
dao_route(Opts) ->
    Targets = [P || {target, #{prefix_len := 128, prefix := P}} <- Opts],
    Transits = [T || {transit, #{parent := Parent} = T} <- Opts,
                     Parent =/= undefined],
    case {Targets, Transits} of
        {[Target | _], [#{parent := Parent, path_lifetime := Lifetime} | _]} ->
            {ok, Target, Parent, Lifetime};
        _ ->
            error
    end.

%% a path lifetime of 0 is a No-Path DAO: forget the target
learn(Target, _Parent, 0, #{parents := Parents} = St) ->
    St#{parents := maps:remove(Target, Parents)};
learn(Target, Parent, _Lifetime, #{parents := Parents} = St) ->
    St#{parents := Parents#{Target => Parent}}.

dao_ack(_Target, #{ack_req := false}, _St) ->
    [];
dao_ack(Target, #{instance := Instance, seq := Seq}, St) ->
    case route(Target, St) of
        {ok, Path} ->
            Msg = #{type => 155,
                    code => 3,
                    checksum => 0,
                    kind => dao_ack,
                    body => #{instance => Instance,
                              seq => Seq,
                              status => 0,
                              dodag_id => undefined,
                              options => []}},
            [{send, routed(Path, Msg, St)}];
        error ->
            []
    end.

%%% packets

dio_to(Dst, #{link_local := Src} = St) ->
    #{instance := Instance,
      version := Version,
      rank := Rank,
      dtsn := DTSN,
      dodag_id := DodagId,
      options := Opts} = St,
    Msg = #{type => 155,
            code => 1,
            checksum => 0,
            kind => dio,
            body => #{instance => Instance,
                      version => Version,
                      rank => Rank,
                      grounded => false,
                      mop => 1,
                      prf => 0,
                      dtsn => DTSN,
                      flags => 0,
                      dodag_id => DodagId,
                      options => Opts}},
    packet(Src, Dst, [], icmpv6:encode(Src, Dst, Msg)).

%% from the root's global address, down a source route
routed(Path, Msg, #{dodag_id := Src}) ->
    {FirstHop, Srh} = rpl_srh:encode(Path),
    Final = lists:last(Path),
    packet(Src, FirstHop, [{routing, Srh}], icmpv6:encode(Src, Final, Msg)).

packet(Src, Dst, Ext, Payload) ->
    #{traffic_class => 0,
      flow_label => 0,
      hop_limit => 64,
      src => Src,
      dst => Dst,
      ext => Ext,
      next_header => 58,
      payload => Payload}.

%%% routes

walk(_Node, _Root, _Parents, _Acc, 0) ->
    %% too deep: a loop in the parent table
    error;
walk(Node, Root, Parents, Acc, Depth) ->
    case maps:find(Node, Parents) of
        {ok, Root} ->
            {ok, [Node | Acc]};
        {ok, Parent} ->
            walk(Parent, Root, Parents, [Node | Acc], Depth - 1);
        error ->
            error
    end.

iid(<<B0, Rest:7/binary>>) ->
    <<(B0 bxor 2), Rest/binary>>.
