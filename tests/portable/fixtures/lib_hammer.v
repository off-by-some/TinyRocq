From Hammer Require Import Tactics.

Example sauto_ex : forall n : nat, n + 0 = n.
Proof. sauto. Qed.
