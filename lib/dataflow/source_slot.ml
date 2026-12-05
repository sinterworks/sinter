(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Path = Sinter_paths.Path

type t = {
  read : Path.t -> (Record.file_status, Run_fault.t) result;
  paths : unit -> (Path.t list, Run_fault.t) result;
}

let make ~read ~paths = { read; paths }
let read slot path = slot.read path
let paths slot = slot.paths ()

(* @satisfies dataflow#run-graph@r1
   A directory-tree slot reads one file by its entry names through calls that
   follow no symbolic link, open no special file, and change nothing. *)
let read_directory content ~root path =
  match
    content ~root (List.map Sinter_text.Text.encode (Path.segments path))
  with
  | Ok (Ok bytes) -> Ok (Record.Found bytes)
  | Ok (Error Sinter_file_read.No_content_file) -> Ok No_file
  | Ok (Error Content_symbolic_link) -> Ok Symbolic_link
  | Ok (Error Not_regular) -> Ok Not_a_regular_file
  | Error (Sinter_file_read.Stopped { limit; _ }) ->
      Error
        (Run_fault.of_limit limit
           ~where:(Sinter_text.Text.encode (Path.to_text path)))
  | _ ->
      Error
        (Run_fault.Read_error
           { path = Some path; detail = "the system cannot read the file" })

let directory_tree ~root ~paths =
  { read = read_directory Sinter_file_read.content ~root; paths }

module Make (S : Sinter_file_read.SYSTEM) = struct
  module W = Sinter_file_read.Walk (S)

  let directory_tree ~root ~paths =
    { read = read_directory W.content ~root; paths }
end
