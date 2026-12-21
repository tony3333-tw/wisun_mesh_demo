%%% wisun_store's Mnesia records; .yaws pages include this file too.

%% one row per node, from the retained wisun/node/<addr>
-record(wisun_node, {id,           % <<"fd00::204:4:4:4">>
                     mac,          % <<"0004000400040004">>
                     parent,       % <<"fd00::203:3:3:3">>
                     hops,         % 1, 2, 3, ... or undefined
                     first_seen,   % Unix seconds
                     last_heard,   % Unix seconds
                     reachable}).  % true | false

%% one row per message, from wisun/rx/<addr>; the oldest are deleted
%% beyond max_rx rows (15 000) in total
-record(wisun_rx, {key,            % {Microseconds, Unique}: time order
                   from,           % <<"fd00::202:2:2:2">>
                   src_port,
                   dst_port,
                   text,           % binary, or undefined
                   data,           % base64 binary, or undefined
                   hops,           % integer or undefined
                   at}).           % Unix seconds, when stored

%% wisun/status
-record(wisun_status, {key = mesh,
                       online,      % true | false
                       at}).        % Unix seconds, when stored

%% wisun_store's settings, made once from the map given to
%% wisun_store:start_link/1; the defaults are the live setup's
-record(store_opts, {host = "localhost",
                     port = 1883,
                     prefix = <<"wisun">>,
                     clientid = <<"wisun_store">>,
                     username,                 % undefined: no login
                     password,
                     max_rx = 15000,           % messages kept in wisun_rx
                     storage = disc_copies}).  % or ram_copies (tests)
