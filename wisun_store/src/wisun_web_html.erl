%%% HTML for the wisun_store web page (v0.2.2), as pure functions: the
%%% .yaws pages read Mnesia and hand the rows here, so everything that
%%% builds the page can be tested without Yaws. Every value that comes
%%% from the mesh is escaped. Times are Unix seconds.
-module(wisun_web_html).

-include("wisun_store.hrl").

-export([status/2,
         nodes/2,
         rx/2,
         ago/2,
         escape/1]).

%%====================================================================
%% Page parts (iodata)
%%====================================================================

%% the wisun_status row -> one line
-spec status(#wisun_status{} | undefined, integer()) -> iodata().
status(undefined, _Now) ->
    <<"<p class=\"status unknown\">wisun_mesh: no status yet</p>">>;
status(#wisun_status{online = true, at = At}, Now) ->
    [<<"<p class=\"status online\">wisun_mesh: online (since ">>, ago(At, Now), <<")</p>">>];
status(#wisun_status{at = At}, Now) ->
    [<<"<p class=\"status offline\">wisun_mesh: offline (since ">>, ago(At, Now), <<")</p>">>].

%% the wisun_node rows -> a table, in the order given
-spec nodes([#wisun_node{}], integer()) -> iodata().
nodes([], _Now) ->
    <<"<p class=\"empty\">No nodes yet.</p>">>;
nodes(Nodes, Now) ->
    [<<"<table class=\"nodes\">\n"
       "<tr><th>Node</th><th>Parent</th><th>Hops</th><th>Reachable</th><th>Last heard</th></tr>\n">>,
     [node_row(N, Now) || N <- Nodes],
     <<"</table>\n">>].

node_row(#wisun_node{id = Id,
                     parent = Parent,
                     hops = Hops,
                     reachable = Reachable,
                     last_heard = Last},
         Now) ->
    [<<"<tr class=\"">>, reachable_class(Reachable), <<"\"><td>">>,
     text(Id),
     <<"</td><td>">>,
     text(Parent),
     <<"</td><td>">>,
     hops(Hops),
     <<"</td><td>">>,
     case Reachable of
         true ->
             <<"yes">>;
         _ ->
             <<"no">>
     end,
     <<"</td><td>">>,
     ago(Last, Now),
     <<"</td></tr>\n">>].

reachable_class(true) ->
    <<"reachable">>;
reachable_class(_) ->
    <<"unreachable">>.

%% the wisun_rx rows -> a table, in the order given (rx/1 gives newest
%% first)
-spec rx([#wisun_rx{}], integer()) -> iodata().
rx([], _Now) ->
    <<"<p class=\"empty\">No messages yet.</p>">>;
rx(Rows, Now) ->
    [<<"<table class=\"rx\">\n"
       "<tr><th>When</th><th>From</th><th>Hops</th><th>Message</th></tr>\n">>,
     [rx_row(R, Now) || R <- Rows],
     <<"</table>\n">>].

rx_row(#wisun_rx{from = From, hops = Hops, text = Text, data = Data, at = At}, Now) ->
    [<<"<tr><td>">>,
     ago(At, Now),
     <<"</td><td>">>,
     text(From),
     <<"</td><td>">>,
     hops(Hops),
     <<"</td><td>">>,
     case Text of
         undefined ->
             [<<"<span class=\"data\">data: ">>, text(Data), <<"</span>">>];
         _ ->
             text(Text)
     end,
     <<"</td></tr>\n">>].

%%====================================================================
%% Small helpers
%%====================================================================

%% Then, seen from Now: "5 s ago", "3 min ago", "2 h ago", "4 d ago"
-spec ago(integer() | undefined, integer()) -> binary().
ago(undefined, _Now) ->
    <<"-">>;
ago(Then, Now) ->
    S = max(Now - Then, 0),
    if
        S < 60 ->
            <<(integer_to_binary(S))/binary, " s ago">>;
        S < 3600 ->
            <<(integer_to_binary(S div 60))/binary, " min ago">>;
        S < 86400 ->
            <<(integer_to_binary(S div 3600))/binary, " h ago">>;
        true ->
            <<(integer_to_binary(S div 86400))/binary, " d ago">>
    end.

%% &, <, >, " and ' as HTML entities
-spec escape(binary()) -> binary().
escape(Bin) ->
    << <<(escape_char(C))/binary>> || <<C>> <= Bin >>.

escape_char($&) ->
    <<"&amp;">>;
escape_char($<) ->
    <<"&lt;">>;
escape_char($>) ->
    <<"&gt;">>;
escape_char($") ->
    <<"&quot;">>;
escape_char($') ->
    <<"&#39;">>;
escape_char(C) ->
    <<C>>.

%% a value from the mesh, escaped; undefined as "-"
text(undefined) ->
    <<"-">>;
text(Bin) when is_binary(Bin) ->
    escape(Bin);
text(Other) ->
    escape(iolist_to_binary(io_lib:format("~p", [Other]))).

hops(undefined) ->
    <<"-">>;
hops(H) when is_integer(H) ->
    integer_to_binary(H);
hops(Other) ->
    text(Other).
