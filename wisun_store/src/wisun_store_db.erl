%%% wisun_store's Mnesia side: the tables, wisun_mesh's MQTT messages
%%% turned into rows, and reading them back (for the shell and the
%%% .yaws pages).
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
init(disc_copies) ->
    ok = disc_schema(mnesia:system_info(is_running)),
    start_tables(disc_copies);
init(ram_copies) ->
    start_tables(ram_copies).

disc_schema(no) ->
    case mnesia:create_schema([node()]) of
        ok ->
            ok;
        {error, {_, {already_exists, _}}} ->
            ok
    end;
disc_schema(_Running) ->
    ok.

start_tables(Storage) ->
    ok = mnesia:start(),
    [ok = create_table(T, Storage) || T <- ?TABLES],
    ok = mnesia:wait_for_tables(?TABLES, 10000).

create_table(Table, Storage) ->
    Opts = [{attributes, fields(Table)},
            {type, type(Table)},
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

%% wisun_rx is kept in time order, so its first key is the oldest
type(wisun_rx) ->
    ordered_set;
type(_) ->
    set.

%%====================================================================
%% MQTT message -> row
%%====================================================================

%% ok: a row was written; ignore: not a topic we keep (<prefix>/tx, an
%% empty retained payload, another prefix); {error, _}: bad JSON
handle(_Topic, <<>>, _Opts) ->
    ignore;
handle(Topic, Payload, #store_opts{prefix = Prefix} = Opts) ->
    route(topic(Prefix, Topic), Payload, Opts).

%% <prefix>/node/..., <prefix>/rx/..., <prefix>/status, or other
topic(Prefix, Topic) ->
    Len = byte_size(Prefix),
    case Topic of
        <<Prefix:Len/binary, "/node/", _/binary>> ->
            node;
        <<Prefix:Len/binary, "/rx/", _/binary>> ->
            rx;
        <<Prefix:Len/binary, "/status">> ->
            status;
        _ ->
            other
    end.

route(other, _Payload, _Opts) ->
    ignore;
route(Kind, Payload, Opts) ->
    case decode(Payload) of
        {ok, Json} ->
            write(Kind, Json, Opts);
        {error, _} = Error ->
            Error
    end.

decode(Payload) ->
    try json:decode(Payload) of
        Json when is_map(Json) ->
            {ok, Json};
        _ ->
            {error, not_an_object}
    catch
        error:_ ->
            {error, bad_json}
    end.

%% JSON is a map only here: it becomes a record straight away
write(node, #{<<"id">> := Id} = J, _Opts) ->
    mnesia:dirty_write(#wisun_node{id = Id,
                                   mac = field(<<"mac">>, J),
                                   parent = field(<<"parent">>, J),
                                   hops = field(<<"hops">>, J),
                                   first_seen = field(<<"first_seen">>, J),
                                   last_heard = field(<<"last_heard">>, J),
                                   reachable = field(<<"reachable">>, J)});
write(rx, #{<<"from">> := From} = J, #store_opts{max_rx = Max}) ->
    ok = mnesia:dirty_write(#wisun_rx{key = new_key(),
                                      from = From,
                                      src_port = field(<<"src_port">>, J),
                                      dst_port = field(<<"dst_port">>, J),
                                      text = field(<<"text">>, J),
                                      data = field(<<"data">>, J),
                                      hops = field(<<"hops">>, J),
                                      at = erlang:system_time(second)}),
    trim(mnesia:table_info(wisun_rx, size) - Max);
write(status, #{<<"online">> := Online}, _Opts) ->
    mnesia:dirty_write(#wisun_status{online = Online,
                                     at = erlang:system_time(second)});
write(node, _J, _Opts) ->
    {error, no_id};
write(rx, _J, _Opts) ->
    {error, no_from};
write(status, _J, _Opts) ->
    {error, no_online}.

%% a JSON field; missing and null are both undefined
field(Key, Json) ->
    case maps:get(Key, Json, null) of
        null ->
            undefined;
        Value ->
            Value
    end.

%% time order, and two messages in the same microsecond never collide
new_key() ->
    {erlang:system_time(microsecond),
     erlang:unique_integer([monotonic, positive])}.

%% delete the N oldest messages
trim(N) when N =< 0 ->
    ok;
trim(N) ->
    ok = mnesia:dirty_delete(wisun_rx, mnesia:dirty_first(wisun_rx)),
    trim(N - 1).

%%====================================================================
%% Reading
%%====================================================================

%% all nodes, in address order
nodes() ->
    lists:keysort(#wisun_node.id, mnesia:dirty_match_object(#wisun_node{_ = '_'})).

%% the N newest messages, newest first
rx(N) ->
    newest(mnesia:dirty_last(wisun_rx), N).

newest('$end_of_table', _N) ->
    [];
newest(_Key, 0) ->
    [];
newest(Key, N) ->
    mnesia:dirty_read(wisun_rx, Key)
        ++ newest(mnesia:dirty_prev(wisun_rx, Key), N - 1).

rx_count() ->
    mnesia:table_info(wisun_rx, size).

status() ->
    case mnesia:dirty_read(wisun_status, mesh) of
        [Status] ->
            Status;
        [] ->
            undefined
    end.

%% empty all three tables (tests)
clear() ->
    [{atomic, ok} = mnesia:clear_table(T) || T <- ?TABLES],
    ok.
