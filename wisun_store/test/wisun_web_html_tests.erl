%%% wisun_web_html (the page's HTML) and wisun_store:tx_json/2 (the
%%% send form's JSON): pure, no Yaws, no Mnesia, no broker.
-module(wisun_web_html_tests).

-include_lib("eunit/include/eunit.hrl").
-include("wisun_store.hrl").

-define(NOW, 1797013600).

escape_test() ->
    ?assertEqual(<<"a &amp; b &lt;i&gt; &quot;q&quot; &#39;s&#39;">>,
                 wisun_web_html:escape(<<"a & b <i> \"q\" 's'">>)),
    %% UTF-8 text passes through unchanged
    Hi = <<"哈囉"/utf8>>,
    ?assertEqual(Hi, wisun_web_html:escape(Hi)).

ago_test() ->
    ?assertEqual(<<"-">>, wisun_web_html:ago(undefined, ?NOW)),
    ?assertEqual(<<"0 s ago">>, wisun_web_html:ago(?NOW, ?NOW)),
    ?assertEqual(<<"59 s ago">>, wisun_web_html:ago(?NOW - 59, ?NOW)),
    ?assertEqual(<<"3 min ago">>, wisun_web_html:ago(?NOW - 200, ?NOW)),
    ?assertEqual(<<"2 h ago">>, wisun_web_html:ago(?NOW - 7300, ?NOW)),
    ?assertEqual(<<"4 d ago">>, wisun_web_html:ago(?NOW - 4 * 86400, ?NOW)),
    %% a clock a little ahead is not "-5 s ago"
    ?assertEqual(<<"0 s ago">>, wisun_web_html:ago(?NOW + 5, ?NOW)).

status_test() ->
    ?assertMatch(<<"<p class=\"status unknown\">", _/binary>>,
                 html(wisun_web_html:status(undefined, ?NOW))),
    ?assertEqual(<<"<p class=\"status online\">wisun_mesh: online (since 10 s ago)</p>">>,
                 html(wisun_web_html:status(#wisun_status{online = true, at = ?NOW - 10}, ?NOW))),
    ?assertMatch(<<"<p class=\"status offline\">", _/binary>>,
                 html(wisun_web_html:status(#wisun_status{online = false, at = ?NOW}, ?NOW))).

nodes_test() ->
    ?assertEqual(<<"<p class=\"empty\">No nodes yet.</p>">>,
                 html(wisun_web_html:nodes([], ?NOW))),
    Html = html(wisun_web_html:nodes([node(2, 1, true), node(4, undefined, false)], ?NOW)),
    %% node 2: reachable, one hop
    ?assert(has(Html, <<"<tr class=\"reachable\"><td>fd00::202:2:2:2</td>"
                        "<td>fd00::201:1:1:1</td><td>1</td><td>yes</td><td>20 s ago</td></tr>">>)),
    %% node 4: gone, no hops
    ?assert(has(Html, <<"<tr class=\"unreachable\"><td>fd00::204:4:4:4</td>">>)),
    ?assert(has(Html, <<"<td>-</td><td>no</td>">>)),
    %% node 2 comes before node 4, as given
    ?assert(pos(Html, <<"fd00::202">>) < pos(Html, <<"fd00::204">>)).

rx_test() ->
    ?assertEqual(<<"<p class=\"empty\">No messages yet.</p>">>,
                 html(wisun_web_html:rx([], ?NOW))),
    Rows = [#wisun_rx{from = <<"fd00::204:4:4:4">>, hops = 3, text = <<"hello <b>7</b>">>, at = ?NOW - 2},
            #wisun_rx{from = <<"fd00::203:3:3:3">>, hops = undefined, data = <<"AP8B">>, at = ?NOW - 70}],
    Html = html(wisun_web_html:rx(Rows, ?NOW)),
    %% text from a node is escaped
    ?assert(has(Html, <<"<td>2 s ago</td><td>fd00::204:4:4:4</td><td>3</td>"
                        "<td>hello &lt;b&gt;7&lt;/b&gt;</td>">>)),
    ?assertNot(has(Html, <<"<b>7</b>">>)),
    %% binary data is shown as base64
    ?assert(has(Html, <<"<td>1 min ago</td><td>fd00::203:3:3:3</td><td>-</td>"
                        "<td><span class=\"data\">data: AP8B</span></td>">>)).

tx_json_test() ->
    ?assertEqual(#{<<"to">> => <<"fd00::204:4:4:4">>, <<"text">> => <<"hi from the web">>},
                 json:decode(wisun_store:tx_json(<<"fd00::204:4:4:4">>, <<"hi from the web">>))),
    %% quotes and UTF-8 survive the JSON
    Text = <<"say \"哈囉\""/utf8>>,
    ?assertEqual(#{<<"to">> => <<"fd00::203:3:3:3">>, <<"text">> => Text},
                 json:decode(wisun_store:tx_json(<<"fd00::203:3:3:3">>, Text))).

%%% helpers

html(IoData) ->
    iolist_to_binary(IoData).

has(Html, Part) ->
    binary:match(Html, Part) =/= nomatch.

pos(Html, Part) ->
    {P, _} = binary:match(Html, Part),
    P.

%% node N with Hops; parent is the node before it
node(N, Hops, Reachable) ->
    #wisun_node{id = addr(N),
                mac = undefined,
                parent = addr(N - 1),
                hops = Hops,
                first_seen = ?NOW - 100,
                last_heard = ?NOW - 20,
                reachable = Reachable}.

addr(N) ->
    D = integer_to_binary(N),
    <<"fd00::20", D/binary, ":", D/binary, ":", D/binary, ":", D/binary>>.
