(* Each tactic below is implemented by a Coq plugin loaded dynamically at
   runtime (a .cmxs, via Dynlink) rather than linked into coqc itself. *)

Require Import Lia.
Example lia_ex : forall n m : nat, n + m = m + n.
Proof. lia. Qed.

Require Import ArithRing.
Example ring_ex : forall n m : nat, (n + m) * (n + m) = n*n + 2*n*m + m*m.
Proof. intros; ring. Qed.

Require Import Bool Btauto.
Example btauto_ex : forall b : bool, b || negb b = true.
Proof. intros; btauto. Qed.

Example firstorder_ex : forall P Q : Prop, (P /\ Q) -> (Q /\ P).
Proof. firstorder. Qed.

From Ltac2 Require Import Ltac2.
Ltac2 Eval 1.
