From Coq Require Import Reals.
From mathcomp Require Import all_ssreflect all_algebra finmap.
From Coquelicot Require Import Coquelicot.
From Equations Require Import Equations.
From stdpp Require Import base.
From ExtLib Require Import Structures.Monads.
From QuickChick Require Import QuickChick.

Example docker_coq_smoke_test (n : nat) : n + 0 = n.
Proof. now rewrite Nat.add_0_r. Qed.
