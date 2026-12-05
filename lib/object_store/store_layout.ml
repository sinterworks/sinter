(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type area = Store | Local | Outside

(* @satisfies object-store#give-store-objects@r1
   Only a path with three or more segments under `.sinter/objects/` is a
   store path, so a file inside `.sinter/local/` or anywhere else outside
   `.sinter/objects/` gives no object. *)
let area path =
  match List.map Sinter_text.Text.encode (Sinter_paths.Path.segments path) with
  | ".sinter" :: "objects" :: _ :: _ -> Store
  | ".sinter" :: "local" :: _ :: _ -> Local
  | _ -> Outside
