(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t =
  | Invalid_input of { what : string; detail : string }
  | Newer_store_file of Sinter_paths.Path.t
  | Broken_store_file of { path : Sinter_paths.Path.t; detail : string }
  | Missing_part of { what : string; recovery_hint : string }
  | Read_error of { path : Sinter_paths.Path.t option; detail : string }
  | Resource_limit of { limit : string; where : string }
  | Store_apply_failed of {
      path : Sinter_paths.Path.t;
      error : Sinter_file_read.Store_fs.write_error;
      partial_writes_applied : bool;
    }

let of_limit limit ~where =
  Resource_limit
    {
      limit =
        (match (limit : Sinter_file_read.Store_fs.limit) with
        | Descriptors -> "file descriptors"
        | Memory -> "memory"
        | File_size -> "file size"
        | Pathname_length -> "pathname length");
      where;
    }
