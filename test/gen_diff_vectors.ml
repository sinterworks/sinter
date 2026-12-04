(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type design = {
  name : string;
  generate : count:int -> Random.State.t -> Yojson.Basic.t list;
}

let designs : design list = []

let usage =
  "Usage: gen_diff_vectors --list\n\
  \       gen_diff_vectors DESIGN --count N --seed S -o PATH"

let fail message =
  prerr_endline ("gen_diff_vectors: " ^ message);
  prerr_endline usage;
  exit 2

let available () =
  match designs with
  | [] -> "no design has a generator"
  | designs ->
      "the designs with a generator are "
      ^ String.concat ", " (List.map (fun design -> design.name) designs)

let write ~design ~count ~seed ~output =
  let state = Random.State.make [| seed |] in
  match
    Out_channel.with_open_bin output (fun channel ->
        List.iter
          (fun line ->
            Out_channel.output_string channel (Yojson.Basic.to_string line);
            Out_channel.output_char channel '\n')
          (design.generate ~count state))
  with
  | () -> ()
  | exception Sys_error message -> fail ("cannot write the vectors: " ^ message)

let () =
  let list = ref false
  and count = ref None
  and seed = ref None
  and output = ref None
  and names = ref [] in
  let positive text =
    match int_of_string_opt text with
    | Some n when n > 0 -> count := Some n
    | _ -> fail ("the count " ^ text ^ " is not a positive integer")
  and integer text =
    match int_of_string_opt text with
    | Some n -> seed := Some n
    | None -> fail ("the seed " ^ text ^ " is not an integer")
  in
  let specs =
    [
      ("--list", Arg.Set list, " Print the designs that have a generator.");
      ("--count", Arg.String positive, "N The number of vector lines.");
      ("--seed", Arg.String integer, "S The seed of the random state.");
      ( "-o",
        Arg.String (fun path -> output := Some path),
        "PATH The file to write." );
    ]
  in
  (match
     Arg.parse_argv Sys.argv (Arg.align specs)
       (fun name -> names := name :: !names)
       usage
   with
  | () -> ()
  | exception Arg.Bad message ->
      prerr_string message;
      exit 2
  | exception Arg.Help message ->
      print_string message;
      exit 0);
  match (!list, List.rev !names) with
  | true, [] when !count = None && !seed = None && !output = None ->
      List.iter (fun design -> print_endline design.name) designs
  | true, [] -> fail "--list takes no --count, --seed, or -o"
  | true, _ -> fail "--list takes no design"
  | false, [] -> fail ("name a design; " ^ available ())
  | false, [ name ] -> (
      match
        List.find_opt (fun design -> String.equal design.name name) designs
      with
      | None ->
          fail ("the design " ^ name ^ " has no generator; " ^ available ())
      | Some design -> (
          match (!count, !seed, !output) with
          | Some count, Some seed, Some output ->
              write ~design ~count ~seed ~output
          | None, _, _ -> fail "name the number of vector lines with --count"
          | _, None, _ -> fail "name the seed with --seed"
          | _, _, None -> fail "name the file to write with -o"))
  | false, _ -> fail "name one design"
