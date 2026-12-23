;;; File    : trickle.lfe
;;; Purpose : Trickle timer (RFC 6206) as pure functions.
;;;
;;; Record version of wisun_mesh/src/trickle.erl (v0.2.3): the timer is
;;; the record `trickle` (include/trickle.lfe). The real code and lfe/
;;; use a map.

(defmodule trickle
  "Trickle timer as pure functions. The caller keeps the clock: at the
  start of each interval it waits fire_at/2 ms, sends, waits until
  interval/1 ms, then calls next/1.
  Redundancy k = 0 (as in the root's DIO config): never suppress."
  (export (new 2) (interval 1) (fire_at 2) (next 1) (reset 1)))

(include-file "../include/trickle.lfe")

(defun new (imin-ms doublings)
  "imin-ms doublings -> timer
  imin-ms: the shortest interval; doublings: how often it may double."
  (make-trickle imin imin-ms
                imax (bsl imin-ms doublings)
                i imin-ms))

(defun interval
  "timer -> ms"
  ([(match-trickle i i)] i))

(defun fire_at
  "timer u -> ms
  When to send in this interval: in [I/2, I); u is a random in [0, 1)."
  ([(match-trickle i i) u]
   (let ((half (div i 2)))
     (+ half (trunc (* u (- i half)))))))

(defun next
  "timer -> timer
  The next interval: twice as long, up to imax."
  ([(= (match-trickle i i imax imax) t)]
   (update-trickle t i (min (* 2 i) imax))))

(defun reset
  "timer -> timer
  Back to imin (inconsistency, e.g. a multicast DIS)."
  ([(= (match-trickle imin imin) t)]
   (update-trickle t i imin)))
