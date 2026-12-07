(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The suite elements and the case elements of a JUnit XML report, as
    [junit#junit-report@r1] defines them. *)

type case = {
  element : Sinter_xml.element;  (** the case element *)
  outer : Sinter_xml.element list;
      (** the outer suite elements of the case element, outermost first *)
}
(** A case element with its outer suite elements. *)

type t = {
  root : Sinter_xml.element;  (** the root element *)
  suites : Sinter_xml.element list;
      (** every suite element, in document order *)
  cases : case list;  (** every case element, in document order *)
}
(** The elements of a report. *)

val read : string -> t option
(** [read bytes] is the elements of [bytes] when [bytes] is a JUnit XML report,
    and [None] otherwise. It reads nothing but [bytes], and it uses no stack
    space that grows with the depth of the document. *)
