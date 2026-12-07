(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type ('content, 'e) node =
  | Directory of (unit -> (('content, 'e) entry list, 'e) result)
  | Regular_file of {
      executable : bool;
      content : unit -> ('content, 'e) result;
    }
  | Symbolic_link of (unit -> (string, 'e) result)
  | Other_kind

and ('content, 'e) entry = {
  name : string;
  ignored : bool;
  node : ('content, 'e) node;
}
