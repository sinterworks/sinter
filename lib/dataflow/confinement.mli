(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The extension confinement of [dataflow@r1]: what an extension node
    [<ns>/<name>] may emit. A core node may emit every record that these
    functions name, except as {!store_write} states. *)

val finding : producer:Node_name.t -> Sinter_findings.Finding_parts.t -> bool
(** [finding ~producer f] is [true] when [producer] is a core node, or when the
    class of [f] has the namespace of [producer]. *)

val object_ : producer:Node_name.t -> Sinter_ontology.Object.t -> bool
(** [object_ ~producer o] is [true] when [producer] is a core node, or when the
    kind of [o] is an extension record kind of the namespace of [producer]. *)

val report : producer:Node_name.t -> Report_record.t -> bool
(** [report ~producer r] is [true] when [producer] is a core node, or when the
    kind of [r] has the namespace of [producer]. *)

val store_write : producer:Node_name.t -> Store_write_intent.t -> bool
(** [store_write ~producer intent] is the slot confinement of condition 1 of
    [dataflow#evaluate-store-write-sink@r1]. For a core [producer], a local
    write or deletion names the slot [sinter], and an object intent is free. For
    an extension [producer] of namespace [ns], an object write names an object
    of an extension kind of [ns], an object deletion names a content ID whose
    kind word has the namespace [ns], and a local write or deletion names the
    slot [ns]. *)
