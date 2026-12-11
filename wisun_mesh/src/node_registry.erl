%%% The mesh nodes as the root knows them, as pure functions: built
%%% from rpl_root_server's route events, read by the MQTT side
%%% (wisun/node/<addr>, v0.2.0b). Times are Unix seconds.
-module(node_registry).

-export([new/1,
         route/4,
         gone/3,
         get/2,
         addrs/2,
         hops/2,
         to_map/2,
         to_json/2,
         addr_text/1]).

-export_type([registry/0, node_info/0]).

-type addr() :: <<_:128>>.
-type node_info() :: #{parent := addr(),
                       first_seen := integer(),
                       last_heard := integer(),
                       reachable := boolean()}.
-type registry() :: #{root := addr(),
                      nodes := #{addr() => node_info()}}.

-define(MAX_DEPTH, 64).

%% Root is the root's global address (rpl_root:dodag_id/1)
-spec new(addr()) -> registry().
new(Root) ->
    #{root => Root, nodes => #{}}.

%% A DAO was heard for Target with Parent at NowS: a new node, a new
%% parent or a refresh. A node that was gone is reachable again.
-spec route(addr(), addr(), integer(), registry()) -> registry().
route(Target, Parent, NowS, #{nodes := Nodes} = Reg) ->
    Node = case maps:find(Target, Nodes) of
               {ok, Old} ->
                   Old#{parent := Parent,
                        last_heard := NowS,
                        reachable := true};
               error ->
                   #{parent => Parent,
                     first_seen => NowS,
                     last_heard => NowS,
                     reachable => true}
           end,
    Reg#{nodes := Nodes#{Target => Node}}.

%% Target's route expired or it sent a No-Path DAO: it stays in the
%% registry, not reachable, with its last parent and last_heard
-spec gone(addr(), integer(), registry()) -> registry().
gone(Target, _NowS, #{nodes := Nodes} = Reg) ->
    case maps:find(Target, Nodes) of
        {ok, Node} ->
            Reg#{nodes := Nodes#{Target := Node#{reachable := false}}};
        error ->
            Reg
    end.

-spec get(addr(), registry()) -> {ok, node_info()} | error.
get(Addr, #{nodes := Nodes}) ->
    maps:find(Addr, Nodes).

%% all | reachable
-spec addrs(all | reachable, registry()) -> [addr()].
addrs(all, #{nodes := Nodes}) ->
    lists:sort(maps:keys(Nodes));
addrs(reachable, #{nodes := Nodes}) ->
    lists:sort([A || {A, #{reachable := true}} <- maps:to_list(Nodes)]).

%% Hops from the root along reachable parents: 1 for a child of the
%% root; undefined if the node or a node on the way is not reachable
-spec hops(addr(), registry()) -> pos_integer() | undefined.
hops(Addr, Reg) ->
    hops(Addr, Reg, 1).

hops(_Addr, _Reg, Depth) when Depth > ?MAX_DEPTH ->
    undefined;
hops(Addr, #{root := Root, nodes := Nodes} = Reg, Depth) ->
    case maps:find(Addr, Nodes) of
        {ok, #{reachable := true, parent := Root}} ->
            Depth;
        {ok, #{reachable := true, parent := Parent}} ->
            hops(Parent, Reg, Depth + 1);
        _ ->
            undefined
    end.

%% The node as the JSON of wisun/node/<addr>; hops is null when the
%% node cannot be reached
-spec to_map(addr(), registry()) -> map().
to_map(Addr, Reg) ->
    {ok, #{parent := Parent,
           first_seen := First,
           last_heard := Last,
           reachable := Reachable}} = get(Addr, Reg),
    #{id => addr_text(Addr),
      mac => mac_text(Addr),
      parent => addr_text(Parent),
      hops => case hops(Addr, Reg) of
                  undefined ->
                      null;
                  H ->
                      H
              end,
      first_seen => First,
      last_heard => Last,
      reachable => Reachable}.

-spec to_json(addr(), registry()) -> binary().
to_json(Addr, Reg) ->
    iolist_to_binary(json:encode(to_map(Addr, Reg))).

%% <<16#fd00:16, ...>> -> <<"fd00::204:4:4:4">>
-spec addr_text(addr()) -> binary().
addr_text(<<A:16/binary>>) ->
    list_to_binary(inet:ntoa(list_to_tuple([W || <<W:16>> <= A]))).

%% the MAC (EUI-64) behind the address: the interface id with the
%% universal/local bit flipped back, as 16 hex digits
mac_text(<<_Prefix:8/binary, B0, Rest:7/binary>>) ->
    list_to_binary([io_lib:format("~2.16.0b", [B]) || <<B>> <= <<(B0 bxor 2), Rest/binary>>]).
