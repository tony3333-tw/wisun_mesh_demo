%%% Trickle timer (RFC 6206) as pure functions. The caller keeps the
%%% clock: at the start of each interval it waits fire_at/2 ms, sends,
%%% waits until interval/1 ms, then calls next/1.
%%% Redundancy k = 0 (as in the root's DIO config): never suppress.
-module(trickle).

-export([new/2,
         interval/1,
         fire_at/2,
         next/1,
         reset/1]).

-export_type([t/0]).

-type t() :: #{imin := pos_integer(),
               imax := pos_integer(),
               i := pos_integer()}.

%% IminMs: the shortest interval; Doublings: how often it may double
-spec new(pos_integer(), non_neg_integer()) -> t().
new(IminMs, Doublings) ->
    #{imin => IminMs,
      imax => IminMs bsl Doublings,
      i => IminMs}.

-spec interval(t()) -> pos_integer().
interval(#{i := I}) ->
    I.

%% When to send in this interval: in [I/2, I), U is a random in [0, 1)
-spec fire_at(t(), float()) -> non_neg_integer().
fire_at(#{i := I}, U) ->
    Half = I div 2,
    Half + trunc(U * (I - Half)).

%% The next interval: twice as long, up to Imax
-spec next(t()) -> t().
next(#{i := I, imax := Imax} = T) ->
    T#{i := min(2 * I, Imax)}.

%% Back to Imin (inconsistency, e.g. a multicast DIS)
-spec reset(t()) -> t().
reset(#{imin := Imin} = T) ->
    T#{i := Imin}.
