(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** The areas of [.sinter/] that [object-store#store-file@r1] names: store paths
    inside [.sinter/objects/] and local paths inside [.sinter/local/]. *)

(** The area of a valid path. *)
type area =
  | Store
      (** a store path: three or more path segments, with [.sinter] as segment 1
          and [objects] as segment 2 *)
  | Local
      (** a local path: three or more path segments, with [.sinter] as segment 1
          and [local] as segment 2 *)
  | Outside
      (** every other valid path, such as [.sinter/objects],
          [.sinter/OBJECTS/a.json], or [.sinter/plugins/acme/index.json] *)

val area : Sinter_paths.Path.t -> area
(** [area path] is the area of [path]. Path segments compare exactly, so letter
    case matters. *)
