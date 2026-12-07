(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The form pins of the vector lines of the valid vector files of a tree, their
    resolved items ([vectors#form-pin-target@r1]), and their findings, as the
    specification [form-pins] of [vectors@r1] defines them. A tree is given by
    its declared items ({!Item.t}), with the position of each item equal to its
    index in the array. *)

type pin = private {
  owner : int;  (** the position of the owner of the vector file *)
  path : Sinter_paths.Path.t;  (** the valid path of the vector file *)
  line : Vector_file.pin;  (** the form pin of the vector line *)
  resolved : int option;
      (** the position of the resolved item of the vector line, or [None] when
          the line has no resolved item *)
}
(** The form pin of one vector line of a valid vector file. *)

val resolve : Item.t array -> (int * Vector_file.t) list -> pin list
(** [resolve items files] is the pin of each vector line of each file of [files]
    whose content is a vector set, where each element of [files] is the position
    of the owner of a vector file and that file. The pins follow the order of
    [files] and then the order of the lines.

    The pin name of a line is the name of the [design] of the owner, or the name
    of the owner when it has no [design], then [#], then the schema part name.
    The resolved item of a line is the only item of [items] whose name is the
    pin name, when exactly one item has that name and the owner holds it: a
    design holds each item whose [design] is its name, and a specification holds
    each item whose [specification] is its name.

    @raise Invalid_argument when an owner is not a position of [items]. *)

val historical :
  Sinter_paths.Path_set.valid option -> Sinter_paths.Path.t -> bool
(** [historical paths path] is [true] when the file at [path] is a historical
    file under the binding [paths] of [historical-paths]
    ([lifecycle#historical-file@r1]): [path] is in the path set, and it does not
    have two or more segments with segment 1 [.sinter]. [None] stands for the
    empty path set, under which no file is historical. *)

val findings :
  tree:Sinter_findings.Slot_name.t ->
  Item.t array ->
  pin list ->
  Sinter_findings.Finding_parts.t list
(** [findings ~tree items pins] is the findings of the classes [dangling-form],
    [invalid-form], and [suspect-form] of the tree slot [tree]:

    - one [dangling-form] finding for each pin with no resolved item;
    - one [invalid-form] finding for each pin whose resolved item is not of the
      kind [schema]; and
    - one [suspect-form] finding for each pin whose resolved item is of the kind
      [schema] and has a [label] that differs as a text from the schema label of
      the pin.

    Each finding has the subject and the location of its pin, no mark, and no
    related message, and it is not ackable. The list holds each finding once, in
    the code point order of the class names and then of the subjects.

    @raise Invalid_argument
      when a resolved item is not a position of [items], or when the name or the
      label of a resolved item makes a message that is not a finding message
      ({!Item}). *)

val retired_findings :
  tree:Sinter_findings.Slot_name.t ->
  Item.t array ->
  historical:(Sinter_paths.Path.t -> bool) ->
  pin list ->
  Sinter_findings.Finding_parts.t list
(** [retired_findings ~tree items ~historical pins] is the findings of the class
    [retired-form] of the tree slot [tree]: one finding for each pin whose
    resolved item is of the kind [schema] and not in force, whose owner is in
    force, and whose [path] is not historical. Each finding has the subject and
    the location of its pin, no mark, and no related message, and it is never
    ackable. The list holds each finding once, in the code point order of the
    subjects.

    @raise Invalid_argument
      when an owner or a resolved item is not a position of [items], or when the
      name of a resolved item of a finding makes a message that is not a finding
      message ({!Item}). *)
