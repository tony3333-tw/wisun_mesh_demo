%%% wisun_web_html (the page as ehtml terms) and wisun_store:tx_json/2
%%% (the send form's JSON): pure, no Yaws, no Mnesia, no broker.
%%% The parts are compared as terms; text from the mesh must come out
%%% escaped, since Yaws 2.2.0's ehtml does not escape it.
-module(wisun_web_html_tests).

-include_lib("eunit/include/eunit.hrl").
-include("wisun_store.hrl").

-define(NOW, 1797013600).

%%% helpers for the terms

escape_test() ->
    ?assertEqual(<<"a &amp; b &lt;i&gt; &quot;q&quot; &#39;s&#39;">>,
                 wisun_web_html:escape(<<"a & b <i> \"q\" 's'">>)),
    %% UTF-8 text passes through unchanged
    Hi = <<"哈囉"/utf8>>,
    ?assertEqual(Hi, wisun_web_html:escape(Hi)).

ago_test() ->
    ?assertEqual("-", wisun_web_html:ago(undefined, ?NOW)),
    ?assertEqual("0 s ago", wisun_web_html:ago(?NOW, ?NOW)),
    ?assertEqual("59 s ago", wisun_web_html:ago(?NOW - 59, ?NOW)),
    ?assertEqual("3 min ago", wisun_web_html:ago(?NOW - 200, ?NOW)),
    ?assertEqual("2 h ago", wisun_web_html:ago(?NOW - 7300, ?NOW)),
    ?assertEqual("4 d ago", wisun_web_html:ago(?NOW - 4 * 86400, ?NOW)),
    %% a clock a little ahead is not "-5 s ago"
    ?assertEqual("0 s ago", wisun_web_html:ago(?NOW + 5, ?NOW)).

%%% the parts

status_test() ->
    ?assertEqual({p, [{class, "status unknown"}], "wisun_mesh: no status yet"},
                 wisun_web_html:status(undefined, ?NOW)),
    ?assertEqual({p, [{class, "status online"}], ["wisun_mesh: online (since ", "10 s ago", ")"]},
                 wisun_web_html:status(#wisun_status{online = true, at = ?NOW - 10}, ?NOW)),
    ?assertMatch({p, [{class, "status offline"}], _},
                 wisun_web_html:status(#wisun_status{online = false, at = ?NOW}, ?NOW)).

nodes_test() ->
    ?assertEqual({p, [{class, "empty"}], "No nodes yet."},
                 wisun_web_html:nodes([], ?NOW)),
    {table, [{class, "nodes"}], [Header, Row2, Row4]} =
        wisun_web_html:nodes([node(2, 1, true), node(4, undefined, false)], ?NOW),
    ?assertEqual({tr, [], [{th, [], "Node"},
                           {th, [], "Parent"},
                           {th, [], "Hops"},
                           {th, [], "Reachable"},
                           {th, [], "Last heard"}]},
                 Header),
    %% node 2: reachable, one hop
    ?assertEqual({tr, [{class, "reachable"}],
                  [{td, [], <<"fd00::202:2:2:2">>},
                   {td, [], <<"fd00::201:1:1:1">>},
                   {td, [], "1"},
                   {td, [], "yes"},
                   {td, [], "20 s ago"}]},
                 Row2),
    %% node 4: gone, no hops
    ?assertMatch({tr, [{class, "unreachable"}],
                  [{td, [], <<"fd00::204:4:4:4">>}, _, {td, [], "-"}, {td, [], "no"}, _]},
                 Row4).

rx_test() ->
    ?assertEqual({p, [{class, "empty"}], "No messages yet."},
                 wisun_web_html:rx([], ?NOW)),
    Rows = [#wisun_rx{from = <<"fd00::204:4:4:4">>, hops = 3, text = <<"hello <b>7</b>">>, at = ?NOW - 2},
            #wisun_rx{from = <<"fd00::203:3:3:3">>, hops = undefined, data = <<"AP8B">>, at = ?NOW - 70}],
    {table, [{class, "rx"}], [_Header, Text, Data]} = wisun_web_html:rx(Rows, ?NOW),
    %% text from a node is escaped
    ?assertEqual({tr, [],
                  [{td, [], "2 s ago"},
                   {td, [], <<"fd00::204:4:4:4">>},
                   {td, [], "3"},
                   {td, [], <<"hello &lt;b&gt;7&lt;/b&gt;">>}]},
                 Text),
    %% binary data is shown as base64
    ?assertEqual({tr, [],
                  [{td, [], "1 min ago"},
                   {td, [], <<"fd00::203:3:3:3">>},
                   {td, [], "-"},
                   {td, [], {span, [{class, "data"}], ["data: ", <<"AP8B">>]}}]},
                 Data).

sent_test() ->
    ?assertEqual({p, [{class, "sent"}], ["Handed to the mesh for ", <<"fd00::204:4:4:4">>]},
                 wisun_web_html:sent(<<"fd00::204:4:4:4">>, ok)),
    ?assertEqual({p, [{class, "notsent"}], ["Not sent: ", <<"not_connected">>]},
                 wisun_web_html:sent(<<"fd00::204:4:4:4">>, {error, not_connected})).

%% the frame: local htmx, the update check, a drop-down that fills itself
page_test() ->
    {html, [], [{head, [], Head}, {body, [], Body}]} = wisun_web_html:page("abc123"),
    ?assert(lists:member({script, [{src, "/js/htmx.min.js"}], []}, Head)),
    ?assert(lists:member({'div', [{id, "update"},
                                  {'hx-get', "/version.yaws?v=abc123"},
                                  {'hx-include', "[name='text']"},
                                  {'hx-trigger', "every 30s"}],
                          []},
                         Body)),
    [Form] = [F || {form, _, _} = F <- Body],
    {form, _, [Select | _]} = Form,
    ?assertEqual({select, [{name, "to"},
                           {'hx-get', "/targets.yaws"},
                           {'hx-trigger', "load, mouseenter, focus"},
                           {'hx-target', "this"}],
                  []},
                 Select),
    %% each live part asks for its own .yaws every 5 s
    ?assert(lists:member({'div', [{id, "topology"},
                                  {'hx-get', "/topology.yaws"},
                                  {'hx-trigger', "load, every 5s"}],
                          []},
                         Body)).

%% the drop-down offers reachable nodes only, escaped, keeping the choice
targets_test() ->
    Odd = #wisun_node{id = <<"<x>">>, parent = addr(1), hops = 1, reachable = true},
    Nodes = [node(2, 1, true), node(4, undefined, false), Odd],
    ?assertEqual([{option, [], <<"fd00::202:2:2:2">>},
                  {option, [], <<"&lt;x&gt;">>}],
                 wisun_web_html:targets(Nodes, <<>>)),
    ?assertEqual([{option, [{selected, "selected"}], <<"fd00::202:2:2:2">>},
                  {option, [], <<"&lt;x&gt;">>}],
                 wisun_web_html:targets(Nodes, <<"fd00::202:2:2:2">>)),
    %% a choice that is no longer reachable is simply not there
    ?assertEqual(wisun_web_html:targets(Nodes, <<>>),
                 wisun_web_html:targets(Nodes, <<"fd00::204:4:4:4">>)),
    ?assertEqual([], wisun_web_html:targets([], <<>>)).

%% same version: nothing; new version: reload, or a bar while typing
update_test() ->
    ?assertEqual({ehtml, []}, wisun_web_html:update("abc", "abc", "")),
    ?assertEqual({ehtml, []}, wisun_web_html:update("abc", "abc", "half a message")),
    ?assertEqual([{header, {"HX-Refresh", "true"}}, {ehtml, []}],
                 wisun_web_html:update("abc", "def", "")),
    {ehtml, {p, [{class, "update"}], Bar}} =
        wisun_web_html:update("abc", "def", "half a message"),
    ?assert(lists:member({a, [{href, "/"}], "Reload"}, Bar)).

%% the version is the module's MD5 in hex, the same on every call
version_test() ->
    V = wisun_web_html:version(),
    ?assertEqual(32, length(V)),
    ?assert(lists:all(fun(C) -> lists:member(C, "0123456789abcdef") end, V)),
    ?assertEqual(V, wisun_web_html:version()).

tx_json_test() ->
    ?assertEqual(#{<<"to">> => <<"fd00::204:4:4:4">>, <<"text">> => <<"hi from the web">>},
                 json:decode(wisun_store:tx_json(<<"fd00::204:4:4:4">>, <<"hi from the web">>))),
    %% quotes and UTF-8 survive the JSON
    Text = <<"say \"哈囉\""/utf8>>,
    ?assertEqual(#{<<"to">> => <<"fd00::203:3:3:3">>, <<"text">> => Text},
                 json:decode(wisun_store:tx_json(<<"fd00::203:3:3:3">>, Text))).

%%% topology/1: the routing tree

topology_empty_test() ->
    ?assertEqual({p, [{class, "empty"}], "No nodes yet."},
                 wisun_web_html:topology([])).

%% the chain 1 <- 2 <- 3 <- 4 of the live runs, exactly
topology_chain_test() ->
    Nodes = [node(4, 3, true), node(2, 1, true), node(3, 2, true)],
    ?assertEqual([{ul, [{class, "tree"}],
                   [{li, [],
                     [{span, [{class, "root"}], <<"fd00::201:1:1:1">>},
                      " ",
                      {span, [{class, "hops"}], "root"},
                      {ul, [],
                       [li(2, "1 hop",
                           [{ul, [],
                             [li(3, "2 hops",
                                 [{ul, [],
                                   [li(4, "3 hops", [])]}])]}])]}]}]},
                  []],
                 wisun_web_html:topology(Nodes)).

%% a branch: nodes 3 and 4 both under node 2, in address order
topology_branch_test() ->
    Nodes = [node(4, 2, true, 2), node(2, 1, true), node(3, 2, true)],
    [{ul, _, [{li, [], [_Root, _, _, {ul, [], [Two]}]}]}, Lost] = wisun_web_html:topology(Nodes),
    ?assertEqual(li(2, "1 hop", [{ul, [], [li(3, "2 hops", []), li(4, "2 hops", [])]}]),
                 Two),
    ?assertEqual([], Lost).

%% node 4 out of range: still under node 3, "not reachable"
topology_unreachable_test() ->
    Nodes = [node(2, 1, true), node(3, 2, true), node(4, undefined, false)],
    Tree = wisun_web_html:topology(Nodes),
    ?assert(contains(Tree, {li, [{class, "unreachable"}],
                            [{span, [{class, "id"}], <<"fd00::204:4:4:4">>},
                             " ",
                             {span, [{class, "hops"}], "not reachable"}]})),
    ?assertMatch([_, []], Tree).

%% node 3's row has not arrived yet: node 4 is "Not connected", and
%% node 3's address is not taken for a second root
topology_orphan_test() ->
    [{ul, _, Roots}, Lost] = wisun_web_html:topology([node(2, 1, true), node(4, 3, true)]),
    ?assertMatch([{li, [], [{span, [{class, "root"}], <<"fd00::201:1:1:1">>} | _]}], Roots),
    ?assertEqual([{p, [{class, "lost"}], "Not connected:"},
                  {ul, [{class, "tree lost"}],
                   [{li, [{class, "reachable"}],
                     [{span, [{class, "id"}], <<"fd00::204:4:4:4">>},
                      " ",
                      {span, [{class, "hops"}], "3 hops"},
                      " ",
                      {span, [{class, "via"}], ["via ", <<"fd00::203:3:3:3">>]}]}]}],
                 Lost).

%% a parent loop (5 <-> 6) and a node that is its own parent end, and
%% are not connected
topology_loop_test() ->
    A = #wisun_node{id = addr(5), parent = addr(6), reachable = false},
    B = #wisun_node{id = addr(6), parent = addr(5), reachable = false},
    Self = #wisun_node{id = addr(7), parent = addr(7), reachable = false},
    [{ul, _, [_Root]}, [_, {ul, _, Lost}]] = wisun_web_html:topology([node(2, 1, true), A, B, Self]),
    ?assertEqual([addr(5), addr(6), addr(7)],
                 [Id || {li, _, [{span, [{class, "id"}], Id} | _]} <- Lost]).

%% addresses are escaped here too
topology_escape_test() ->
    Odd = #wisun_node{id = <<"<b>">>, parent = addr(1), hops = 1, reachable = true},
    Tree = wisun_web_html:topology([Odd]),
    ?assert(contains(Tree, {span, [{class, "id"}], <<"&lt;b&gt;">>})),
    ?assertNot(contains(Tree, {span, [{class, "id"}], <<"<b>">>})).

%%% helpers

%% the <li> of node N in the tree, with what is below it
li(N, Distance, Sub) ->
    {li, [{class, "reachable"}],
     [{span, [{class, "id"}], addr(N)},
      " ",
      {span, [{class, "hops"}], Distance}
      | Sub]}.

%% is Part anywhere inside the ehtml term?
contains(Part, Part) ->
    true;
contains({_Tag, _Attrs, Body}, Part) ->
    contains(Body, Part);
contains([H | T], Part) ->
    contains(H, Part) orelse contains(T, Part);
contains(_, _) ->
    false.

%% node N with Hops; parent is the node before it
node(N, Hops, Reachable) ->
    node(N, Hops, Reachable, N - 1).

%% node N with Hops under node Parent
node(N, Hops, Reachable, Parent) ->
    #wisun_node{id = addr(N),
                mac = undefined,
                parent = addr(Parent),
                hops = Hops,
                first_seen = ?NOW - 100,
                last_heard = ?NOW - 20,
                reachable = Reachable}.

addr(N) ->
    D = integer_to_binary(N),
    <<"fd00::20", D/binary, ":", D/binary, ":", D/binary, ":", D/binary>>.
