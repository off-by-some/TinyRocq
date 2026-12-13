From mathcomp Require Import all_ssreflect all_algebra.
From mathcomp.algebra_tactics Require Import ring.
Local Open Scope ring_scope.

Example ring_ex (R : comRingType) (x y : R) : x + y = y + x.
Proof. ring. Qed.
