(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The target of an inline citation, as the design [identifiers@r1] defines it.
*)

val read : Binding.t -> string -> Target.t option
(** [read binding target] is the values of [target], the text of the destination
    of an inline citation after [sinter:], when [target] matches the production
    [inline-destination] after [sinter:] under [binding]: an optional kind word
    and [:], then a name, [@], and a revision, or an external ID with an
    optional [#] and part name. An external target matches only as an external
    reference whose namespace name belongs to [binding]. It is [None] otherwise.
*)
