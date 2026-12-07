(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The vector files of a tree and their findings, as the specification
    [bindings] of [vectors@r1] defines them. A tree is given by its declared
    items ({!Item.t}), with the position of each item equal to its index in the
    array, and by the valid paths of its files. *)

val owners :
  Item.t array ->
  Vector_files.t ->
  paths:Sinter_paths.Path.t list ->
  (int * Sinter_paths.Path.t) list
(** [owners items binding ~paths] is each item that has a vector file in the
    tree, with the path of that vector file, in the code point order of the
    names of the items. An item has a vector file when it is eligible for a
    vector file ([vectors#vector-file@r1]), a pair of [binding] maps its name to
    a path, and [paths] holds that path. *)

val findings :
  tree:Sinter_findings.Slot_name.t ->
  Item.t array ->
  Vector_files.t ->
  paths:Sinter_paths.Path.t list ->
  files:Vector_file.t list ->
  Sinter_findings.Finding_parts.t list
(** [findings ~tree items binding ~paths ~files] is the findings of the classes
    [invalid-vector-file] and [orphan-vector-file] of the tree slot [tree].
    [files] gives the content of vector files by path.

    - One [invalid-vector-file] finding for each pair of [binding] whose path
      [paths] does not hold, whose target name is the name of no eligible item,
      or whose path is the path of an element of [files] with the content
      [Not_a_vector_set]. Its subject is the path of the pair. Its location is
      the whole file at that path when [paths] holds the path, and none
      otherwise. Its message names the first of the three conditions that holds.
    - One [orphan-vector-file] finding for each element of [paths] whose text
      ends with [.test-vectors.jsonl], that does not have two or more segments
      with segment 1 [.sinter], and that no pair of [binding] has as its path.
      Its subject is the path, and its location is the whole file.

    Each finding has no mark and no related message, and it is not ackable. The
    list holds each finding once, in the code point order of the class names and
    then of the subjects. *)
