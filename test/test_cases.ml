(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let binary = Filename.concat (Sys.getcwd ()) "../bin/main.exe"

let tests =
  let mode =
    match
      Fixture.mode_of_environment
        ~promote:(Sys.getenv_opt "SINTER_PROMOTE")
        ~source_root:(Sys.getenv_opt "DUNE_SOURCEROOT")
    with
    | Ok mode -> mode
    | Error reason ->
        prerr_endline reason;
        exit 2
  in
  let written = ref [] in
  (match mode with
  | Fixture.Compare -> ()
  | Fixture.Promote_into _ ->
      at_exit (fun () ->
          Format.print_flush ();
          match List.rev !written with
          | [] -> print_endline "SINTER_PROMOTE: no expected file changed."
          | paths ->
              List.iter (Printf.printf "SINTER_PROMOTE: wrote %s\n") paths));
  Fixture.tests ~binary mode
    ~on_write:(fun path -> written := path :: !written)
    "cases"
