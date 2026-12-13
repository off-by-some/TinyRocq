From Cdcl Require Import Itauto.

Example itauto_ex : forall P Q : Prop, (P /\ Q) -> (Q /\ P).
Proof. itauto. Qed.
