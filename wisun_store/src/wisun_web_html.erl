%%% The wisun_store web page as Yaws ehtml terms (v0.2.2, ehtml since
%%% v0.2.3c). The .yaws pages read Mnesia and return
%%% {ehtml, wisun_web_html:...}; everything here is plain Erlang terms,
%%% so it is tested without Yaws.
%%%
%%% Keeping an open tab current (v0.2.3d): the frame carries the
%%% version of this module, and every 30 s the tab asks version.yaws
%%% whether that is still the running one; the send form's drop-down
%%% fills itself from targets.yaws. htmx is served from priv/www/js.
%%%
%%% Yaws 2.2.0 does not escape text in ehtml (yaws_api:ehtml_expand/1
%%% has its htmlize call commented out), so every value that comes from
%%% the mesh goes through text/1. Times are Unix seconds.
-module(wisun_web_html).

-include("wisun_store.hrl").

-export([page/1,
         version/0,
         update/3,
         targets/2,
         status/2,
         topology/1,
         nodes/2,
         rx/2,
         sent/2,
         ago/2,
         escape/1]).

%% htmx 1.9.12, a copy in priv/www/js (no CDN)
-define(HTMX, "/js/htmx.min.js").

%%====================================================================
%% The page
%%====================================================================

%% index.yaws: the frame; the parts are fetched by htmx every 5 s.
%% Version is version/0 when the frame was made.
page(Version) ->
    {html, [],
     [{head, [],
       [{meta, [{charset, "utf-8"}]},
        {title, [], "wisun_mesh"},
        {script, [{src, ?HTMX}], []},
        {style, [], css()}]},
      {body, [],
       [{h1, [], "wisun_mesh"},
        update_check(Version),
        live("status"),
        {h2, [], "Topology"},
        live("topology"),
        {h2, [], "Nodes"},
        live("nodes"),
        {h2, [], "Send a message"},
        send_form(),
        {'div', [{id, "sent"}], []},
        {h2, [], "Latest messages"},
        live("rx")]}]}.

%% a part of the page that htmx reloads from /Name.yaws every 5 s
live(Name) ->
    {'div', [{id, Name},
             {'hx-get', "/" ++ Name ++ ".yaws"},
             {'hx-trigger', "load, every 5s"}],
     []}.

%% every 30 s: is this frame still the running version? The message
%% box goes along, so version.yaws knows whether a reload would lose
%% what is being typed.
update_check(Version) ->
    {'div', [{id, "update"},
             {'hx-get', "/version.yaws?v=" ++ Version},
             {'hx-include', "[name='text']"},
             {'hx-trigger', "every 30s"}],
     []}.

%% The drop-down fills itself from targets.yaws when the page loads
%% and again when the mouse or the keyboard comes to it, so a node that
%% joins later is there. Its own hx-target, or it would inherit the
%% form's #sent.
send_form() ->
    {form, [{'hx-post', "/send.yaws"},
            {'hx-target', "#sent"}],
     [{select, [{name, "to"},
                {'hx-get', "/targets.yaws"},
                {'hx-trigger', "load, mouseenter, focus"},
                {'hx-target', "this"}],
       []},
      " ",
      {input, [{name, "text"},
               {size, "40"},
               {placeholder, "hi from the web"}]},
      " ",
      {button, [{type, "submit"}], "Send"}]}.

css() ->
    "body { font-family: sans-serif; margin: 1.5em; color: #222; }\n"
    "h1 { margin-bottom: 0.2em; }\n"
    "h2 { margin-top: 1.4em; font-size: 1.1em; }\n"
    "table { border-collapse: collapse; }\n"
    "th, td { border-bottom: 1px solid #ddd; padding: 0.3em 0.8em; text-align: left; }\n"
    "th { background: #f4f4f4; }\n"
    "tr.unreachable td { color: #999; }\n"
    ".status.online { color: #1a7f37; }\n"
    ".status.offline { color: #b42318; }\n"
    ".empty, .status.unknown { color: #777; }\n"
    ".sent { color: #1a7f37; }\n"
    ".notsent { color: #b42318; }\n"
    ".data { font-family: monospace; }\n"
    "ul.tree, ul.tree ul { list-style: none; margin: 0; padding-left: 1.4em; }\n"
    "ul.tree { padding-left: 0; }\n"
    "ul.tree li { position: relative; padding: 0.15em 0 0.15em 1em; }\n"
    "ul.tree ul li { border-left: 1px solid #bbb; }\n"
    "ul.tree ul li:last-child { border-left-color: transparent; }\n"
    "ul.tree ul li::before { content: \"\"; position: absolute; left: -1px; top: 0;"
    " width: 0.8em; height: 0.9em; border-left: 1px solid #bbb; border-bottom: 1px solid #bbb; }\n"
    "ul.tree .root { font-weight: bold; }\n"
    "ul.tree .hops, ul.tree .via { color: #666; font-size: 0.9em; }\n"
    "ul.tree li.unreachable > .id { color: #999; text-decoration: line-through; }\n"
    ".lost { color: #b42318; margin-bottom: 0.2em; }\n"
    ".update { background: #fff3cd; border: 1px solid #d4a017; padding: 0.4em 0.8em; }\n".

%%====================================================================
%% Keeping the tab current (v0.2.3d)
%%====================================================================

%% The running version of the page: this module's MD5, which changes
%% whenever the module is rebuilt with a change.
version() ->
    binary_to_list(binary:encode_hex(?MODULE:module_info(md5), lowercase)).

%% version.yaws: the answer to a tab whose frame is version Old, while
%% New runs, and whose message box holds Text. Returns what out/1
%% returns.
update(Version, Version, _Text) ->
    {ehtml, []};
update(_Old, _New, "") ->
    [{header, {"HX-Refresh", "true"}},
     {ehtml, []}];
update(_Old, _New, _Text) ->
    {ehtml, reload_bar()}.

reload_bar() ->
    {p, [{class, "update"}],
     ["This page has a new version. ",
      {a, [{href, "/"}], "Reload"},
      " (it reloads by itself once the message box is empty)"]}.

%% targets.yaws: the drop-down's options, the reachable nodes, with To
%% still chosen if it is one of them
targets(Nodes, To) ->
    [{option, chosen(Id, To), text(Id)}
     || #wisun_node{id = Id, reachable = true} <- Nodes].

chosen(Id, Id) ->
    [{selected, "selected"}];
chosen(_Id, _To) ->
    [].

%%====================================================================
%% The parts
%%====================================================================

%% status.yaws
status(undefined, _Now) ->
    {p, [{class, "status unknown"}], "wisun_mesh: no status yet"};
status(#wisun_status{online = true, at = At}, Now) ->
    {p, [{class, "status online"}], ["wisun_mesh: online (since ", ago(At, Now), ")"]};
status(#wisun_status{at = At}, Now) ->
    {p, [{class, "status offline"}], ["wisun_mesh: offline (since ", ago(At, Now), ")"]}.

%% nodes.yaws: one row per node, in the order given
nodes([], _Now) ->
    empty("No nodes yet.");
nodes(Nodes, Now) ->
    {table, [{class, "nodes"}],
     [header(["Node", "Parent", "Hops", "Reachable", "Last heard"])
      | [node_row(N, Now) || N <- Nodes]]}.

node_row(#wisun_node{id = Id,
                     parent = Parent,
                     hops = Hops,
                     reachable = Reachable,
                     last_heard = Last},
         Now) ->
    {tr, [{class, reachable(Reachable)}],
     [{td, [], text(Id)},
      {td, [], text(Parent)},
      {td, [], hops(Hops)},
      {td, [], yes_no(Reachable)},
      {td, [], ago(Last, Now)}]}.

%% rx.yaws: one row per message, in the order given (newest first)
rx([], _Now) ->
    empty("No messages yet.");
rx(Rows, Now) ->
    {table, [{class, "rx"}],
     [header(["When", "From", "Hops", "Message"])
      | [rx_row(R, Now) || R <- Rows]]}.

rx_row(#wisun_rx{from = From, hops = Hops, text = Text, data = Data, at = At}, Now) ->
    {tr, [],
     [{td, [], ago(At, Now)},
      {td, [], text(From)},
      {td, [], hops(Hops)},
      {td, [], message(Text, Data)}]}.

%% text if the node sent text, otherwise its data in base64
message(undefined, Data) ->
    {span, [{class, "data"}], ["data: ", text(Data)]};
message(Text, _Data) ->
    text(Text).

%% send.yaws: what became of the form. UDP has no receipt, so "ok"
%% only means it was published on <prefix>/tx for wisun_mesh to send.
sent(To, ok) ->
    {p, [{class, "sent"}], ["Handed to the mesh for ", text(To)]};
sent(_To, {error, Reason}) ->
    {p, [{class, "notsent"}], ["Not sent: ", text(io_lib:format("~p", [Reason]))]}.

%%====================================================================
%% topology.yaws: the routing tree (v0.2.3a)
%%====================================================================

%% The root is the parent of the one-hop nodes that is not a node
%% itself. Its children follow in address order, theirs below them.
%% Unreachable nodes stay under their last parent. Nodes the root
%% cannot reach (parent not known yet, a parent loop) are listed under
%% "Not connected".
%%
%% This ends: every node has one parent, so a node reached from a root
%% has a chain of parents ending at that root and cannot be in a loop.
topology([]) ->
    empty("No nodes yet.");
topology(Nodes) ->
    Children = children(Nodes),
    {Trees, Placed} = lists:unzip([root(R, Children) || R <- roots(Nodes)]),
    InTree = lists:append(Placed),
    Lost = [N || #wisun_node{id = Id} = N <- by_id(Nodes),
                 not lists:member(Id, InTree)],
    [tree(Trees), lost(Lost)].

%% Parent => its children, each list in address order
children(Nodes) ->
    lists:foldl(fun(#wisun_node{parent = P} = N, M) ->
                        M#{P => by_id([N | maps:get(P, M, [])])}
                end,
                #{},
                Nodes).

%% parents that are not nodes; of these, the parents of one-hop nodes
%% (a parent whose row has not arrived yet is not a root)
roots(Nodes) ->
    Ids = [Id || #wisun_node{id = Id} <- Nodes],
    Outside = lists:usort([P || #wisun_node{parent = P} <- Nodes,
                                P =/= undefined,
                                not lists:member(P, Ids)]),
    case lists:usort([P || #wisun_node{parent = P, hops = 1} <- Nodes,
                           lists:member(P, Outside)]) of
        [] ->
            Outside;
        OneHop ->
            OneHop
    end.

%% {the root's <li>, the ids placed under it}
root(Root, Children) ->
    {Sub, Placed} = below(Root, Children),
    {{li, [],
      [{span, [{class, "root"}], text(Root)},
       " ",
       {span, [{class, "hops"}], "root"}
       | Sub]},
     Placed}.

%% {[<ul>] or [], ids placed} for everything under Parent
below(Parent, Children) ->
    case maps:get(Parent, Children, []) of
        [] ->
            {[], []};
        Kids ->
            {Items, Placed} = lists:unzip([branch(K, Children) || K <- Kids]),
            {[{ul, [], Items}], lists:append(Placed)}
    end.

branch(#wisun_node{id = Id} = N, Children) ->
    {Sub, Placed} = below(Id, Children),
    {{li, [{class, reachable(N#wisun_node.reachable)}], item(N) ++ Sub},
     [Id | Placed]}.

%% a node's address and how far it is
item(#wisun_node{id = Id, hops = Hops, reachable = Reachable}) ->
    [{span, [{class, "id"}], text(Id)},
     " ",
     {span, [{class, "hops"}], distance(Reachable, Hops)}].

distance(true, 1) ->
    "1 hop";
distance(true, Hops) when is_integer(Hops) ->
    integer_to_list(Hops) ++ " hops";
distance(true, _) ->
    "-";
distance(_, _) ->
    "not reachable".

tree([]) ->
    [];
tree(Items) ->
    {ul, [{class, "tree"}], Items}.

lost([]) ->
    [];
lost(Nodes) ->
    [{p, [{class, "lost"}], "Not connected:"},
     {ul, [{class, "tree lost"}],
      [{li, [{class, reachable(R)}],
        item(N) ++ [" ", {span, [{class, "via"}], ["via ", text(P)]}]}
       || #wisun_node{parent = P, reachable = R} = N <- Nodes]}].

%%====================================================================
%% Small helpers
%%====================================================================

%% Then, seen from Now: "5 s ago", "3 min ago", "2 h ago", "4 d ago"
ago(undefined, _Now) ->
    "-";
ago(Then, Now) ->
    ago(max(Now - Then, 0)).

ago(S) when S < 60 ->
    integer_to_list(S) ++ " s ago";
ago(S) when S < 3600 ->
    integer_to_list(S div 60) ++ " min ago";
ago(S) when S < 86400 ->
    integer_to_list(S div 3600) ++ " h ago";
ago(S) ->
    integer_to_list(S div 86400) ++ " d ago".

%% &, <, >, " and ' as HTML entities
escape(Bin) ->
    << <<(entity(C))/binary>> || <<C>> <= Bin >>.

entity($&) ->
    <<"&amp;">>;
entity($<) ->
    <<"&lt;">>;
entity($>) ->
    <<"&gt;">>;
entity($") ->
    <<"&quot;">>;
entity($') ->
    <<"&#39;">>;
entity(C) ->
    <<C>>.

%% a value from the mesh, escaped; undefined as "-"
text(undefined) ->
    "-";
text(Bin) when is_binary(Bin) ->
    escape(Bin);
text(Chars) ->
    escape(iolist_to_binary(Chars)).

hops(undefined) ->
    "-";
hops(Hops) ->
    integer_to_list(Hops).

yes_no(true) ->
    "yes";
yes_no(_) ->
    "no".

reachable(true) ->
    "reachable";
reachable(_) ->
    "unreachable".

header(Titles) ->
    {tr, [], [{th, [], T} || T <- Titles]}.

empty(Text) ->
    {p, [{class, "empty"}], Text}.

by_id(Nodes) ->
    lists:keysort(#wisun_node.id, Nodes).
