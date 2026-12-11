%%% wisun_store's Mnesia side: the tables, turning wisun_mesh's MQTT
%%% messages into rows, and reading them back (for the shell now, for
%%% the .yaws pages in v0.2.2).
-module(wisun_store_db).

-include("wisun_store.hrl").

-export([init/1,
         handle/3,
         nodes/0,
         rx/1,
         rx_count/0,
         status/0,
         clear/0]).

-define(TABLES, [wisun_node, wisun_rx, wisun_status]).

%%====================================================================
%% Tables
%%====================================================================

%% disc_copies: the live runs, on a named node (rebar3 shell --sname
%% wisun_store); the schema and tables are made the first time and
%% reused after that.
%% ram_copies: the tests; nothing is written to disk.
-spec init(disc_copies | ram_copies) -> ok.
init(disc_copies) ->
    case mnesia:system_info(is_running) of
        no ->
            case mnesia:create_schema([node()]) of
                ok ->
                    ok;
                {error, {_, {already_exists, _}}} ->
                    ok
            end;
        _ ->
            ok
    end,
    start_tables(disc_copies);
init(ram_copies) ->
    start_tables(ram_copies).

start_tables(Storage) ->
    ok = mnesia:start(),
    lists:foreach(fun(Table) -> ok = create_table(Table, Storage) end, ?TABLES),
    ok = mnesia:wait_for_tables(?TABLES, 10000).

create_table(Table, Storage) ->
    Opts = [{attributes, fields(Table)},
            {type, case Table of
                       wisun_rx ->
                           ordered_set;
                       _ ->
                           set
                   end},
            {Storage, [node()]}],
    case mnesia:create_table(Table, Opts) of
        {atomic, ok} ->
            ok;
        {aborted, {already_exists, Table}} ->
            ok
    end.

fields(wisun_node) ->
    record_info(fields, wisun_node);
fields(wisun_rx) ->
    record_info(fields, wisun_rx);
fields(wisun_status) ->
    record_info(fields, wisun_status).

%%====================================================================
%% MQTT message -> row
%%====================================================================

%% Opts: #{prefix => <<"wisun">>, max_rx => 15000}
%% ok: a row was written; ignore: not a topic we keep (wisun/tx, an
%% empty retained payload, another prefix); {error, _}: bad JSON
-spec handle(binary(), binary(), map()) -> ok | ignore | {error, term()}.
handle(_Topic, <<>>, _Opts) ->
    ignore;
handle(Topic, Payload, #{prefix := Prefix} = Opts) ->
    Len = byte_size(Prefix),
    case Topic of
        <<Prefix:Len/binary, "/node/", _/binary>> ->
            with_json(Payload, fun node/2, Opts);
        <<Prefix:Len/binary, "/rx/", _/binary>> ->
            with_json(Payload, fun rx/2, Opts);
        <<Prefix:Len/binary, "/status">> ->
            with_json(Payload, fun status/2, Opts);
        _ ->
            ignore
    end.

with_json(Payload, Fun, Opts) ->
    try json:decode(Payload) of
        Map when is_map(Map) ->
            Fun(Map, Opts);
        _ ->
            {error, not_an_object}
    catch
        error:_ ->
            {error, bad_json}
    end.

node(#{<<"id">> := Id} = M, _Opts) ->
    mnesia:dirty_write(#wisun_node{id = Id,
                                   mac = maps:get(<<"mac">>, M, undefined),
                                   parent = maps:get(<<"parent">>, M, undefined),
                                   hops = value(maps:get(<<"hops">>, M, null)),
                                   first_seen = maps:get(<<"first_seen">>, M, undefined),
                                   last_heard = maps:get(<<"last_heard">>, M, undefined),
                                   reachable = maps:get(<<"reachable">>, M, undefined)});
node(_M, _Opts) ->
    {error, no_id}.

rx(#{<<"from">> := From} = M, #{max_rx := Max}) ->
    Key = {erlang:system_time(microsecond),
           erlang:unique_integer([monotonic, positive])},
    ok = mnesia:dirty_write(#wisun_rx{key = Key,
                                      from = From,
                                      src_port = maps:get(<<"src_port">>, M, undefined),
                                      dst_port = maps:get(<<"dst_port">>, M, undefined),
                                      text = maps:get(<<"text">>, M, undefined),
                                      data = maps:get(<<"data">>, M, undefined),
                                      hops = value(maps:get(<<"hops">>, M, null)),
                                      at = erlang:system_time(second)}),
    trim(mnesia:table_info(wisun_rx, size) - Max);
rx(_M, _Opts) ->
    {error, no_from}.

status(#{<<"online">> := Online}, _Opts) ->
    mnesia:dirty_write(#wisun_status{online = Online,
                                     at = erlang:system_time(second)});
status(_M, _Opts) ->
    {error, no_online}.

%% JSON null -> undefined
value(null) ->
    undefined;
value(V) ->
    V.

%% delete the N oldest messages (the ordered_set's first keys)
trim(N) when N =< 0 ->
    ok;
trim(N) ->
    case mnesia:dirty_first(wisun_rx) of
        '$end_of_table' ->
            ok;
        Key ->
            ok = mnesia:dirty_delete(wisun_rx, Key),
            trim(N - 1)
    end.

%%====================================================================
%% Reading
%%====================================================================

%% all nodes, in id order
-spec nodes() -> [#wisun_node{}].
nodes() ->
    lists:keysort(#wisun_node.id, mnesia:dirty_match_object(#wisun_node{_ = '_'})).

%% the N newest messages, newest first
-spec rx(non_neg_integer()) -> [#wisun_rx{}].
rx(N) ->
    newest(mnesia:dirty_last(wisun_rx), N, []).

newest('$end_of_table', _N, Acc) ->
    lists:reverse(Acc);
newest(_Key, 0, Acc) ->
    lists:reverse(Acc);
newest(Key, N, Acc) ->
    Acc1 = mnesia:dirty_read(wisun_rx, Key) ++ Acc,
    newest(mnesia:dirty_prev(wisun_rx, Key), N - 1, Acc1).

-spec rx_count() -> non_neg_integer().
rx_count() ->
    mnesia:table_info(wisun_rx, size).

-spec status() -> #wisun_status{} | undefined.
status() ->
    case mnesia:dirty_read(wisun_status, mesh) of
        [Status] ->
            Status;
        [] ->
            undefined
    end.

%% empty all three tables (tests)
-spec clear() -> ok.
clear() ->
    lists:foreach(fun(Table) -> {atomic, ok} = mnesia:clear_table(Table) end, ?TABLES).
