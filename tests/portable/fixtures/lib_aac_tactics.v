From Coq Require Import ZArith.
From AAC_tactics Require Import AAC.
From AAC_tactics Require Instances.
Import Instances.Z.
Open Scope Z_scope.

Example aac_ex : forall x y z : Z, x + (y + z) = z + (y + x).
Proof. intros. aac_reflexivity. Qed.
