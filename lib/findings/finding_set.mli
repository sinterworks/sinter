(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Sets of findings with one set of parts for each finding and scope, as the
    requirement [give-consistent-findings@r1] of the design [findings@r1] asks.

    Two findings share a scope when both have no tree, or both have equal tree
    slot names as {!Slot_name.equal} decides. A finding set holds at most one
    finding for each finding identity and scope. *)

type t
(** A finding set. *)

type error =
  | Conflict of Finding_parts.t
      (** the set already holds this finding, which has the same finding
          identity and scope as the new finding and disagrees on at least one
          part *)

val empty : t
(** [empty] is the finding set of no findings. *)

val add : Finding_parts.t -> t -> (t, error) result
(** [add finding set] is [Ok set'] when [set] holds no finding with the same
    finding identity and scope as [finding] that disagrees on any part as
    {!Finding_parts.equal} decides. [set'] holds the findings of [set], plus
    [finding] when [set] did not already hold an equal finding. It is
    [Error (Conflict other)] otherwise, where [other] is the conflicting finding
    already in [set]. *)

val find : t -> Slot_name.t option -> Finding_id.t -> Finding_parts.t option
(** [find set tree id] is the finding of [set] with identity [id] and scope
    [tree], or [None] when [set] holds no such finding. *)

val elements : t -> Finding_parts.t list
(** [elements set] is the findings of [set], each once, in the order in which
    {!add} first added them. *)
