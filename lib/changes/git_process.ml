(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = { git : string; environment : string array; prefix : string list }

type failure = {
  arguments : string list;
  status : Unix.process_status;
  stderr : string;
}

(* @satisfies changes#{run-no-configured-programs@r1, perform-no-remote-transfers@r1, keep-working-tree-files-unchanged@r1, keep-refs-unchanged@r1}
   Every run turns off the pager, a lazy fetch, replacement refs, optional
   locks, the file system monitor, hooks, every transport protocol, the
   command for alternate refs, and the untracked cache, and these options of
   the command line take precedence over every configuration file. *)
let fixed =
  [
    "--no-pager";
    "--no-lazy-fetch";
    "--no-replace-objects";
    "--no-optional-locks";
    "-c";
    "core.fsmonitor=false";
    "-c";
    "core.hooksPath=/dev/null";
    "-c";
    "protocol.allow=never";
    "-c";
    "core.alternateRefsCommand=false";
    "-c";
    "core.untrackedCache=false";
  ]

let make ~git ~environment arguments =
  { git; environment; prefix = fixed @ arguments }

let rec again f x =
  try f x with Unix.Unix_error (Unix.EINTR, _, _) -> again f x

let rec wait pid =
  match Unix.waitpid [] pid with
  | _, status -> status
  | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait pid

let not_started arguments error =
  { arguments; status = Unix.WEXITED 127; stderr = Unix.error_message error }

let spawn t arguments ~stdin ~stdout ~stderr =
  Unix.create_process_env t.git
    (Array.of_list ((t.git :: t.prefix) @ arguments))
    t.environment stdin stdout stderr

external read_some : Unix.file_descr -> string = "sinter_changes_read"

let drain out err =
  let output = ref [] and errors = ref [] in
  let rec loop open_ =
    if open_ <> [] then
      let ready, _, _ = again (fun fds -> Unix.select fds [] [] (-1.0)) open_ in
      loop
        (List.filter
           (fun fd ->
             (not (List.mem fd ready))
             ||
             let piece = again read_some fd in
             let found = if fd = out then output else errors in
             found := piece :: !found;
             piece <> "")
           open_)
  in
  loop [ out; err ];
  (String.concat "" (List.rev !output), String.concat "" (List.rev !errors))

let closing descriptors = List.iter Unix.close descriptors

let guarded cleanup f =
  match f () with
  | value -> value
  | exception error ->
      cleanup ();
      raise error

let run t arguments =
  match
    let null =
      Unix.openfile "/dev/null" [ Unix.O_RDONLY; Unix.O_CLOEXEC ] Int.zero
    in
    Fun.protect
      ~finally:(fun () -> Unix.close null)
      (fun () ->
        let out_r, out_w = Unix.pipe ~cloexec:true () in
        let err_r, err_w =
          guarded
            (fun () -> closing [ out_r; out_w ])
            (fun () -> Unix.pipe ~cloexec:true ())
        in
        let pid =
          Fun.protect
            ~finally:(fun () -> closing [ out_w; err_w ])
            (fun () ->
              guarded
                (fun () -> closing [ out_r; err_r ])
                (fun () ->
                  spawn t arguments ~stdin:null ~stdout:out_w ~stderr:err_w))
        in
        let output, errors =
          guarded
            (fun () -> ignore (wait pid))
            (fun () ->
              Fun.protect
                ~finally:(fun () -> closing [ out_r; err_r ])
                (fun () -> drain out_r err_r))
        in
        (wait pid, output, errors))
  with
  | Unix.WEXITED 0, output, _ -> Ok output
  | status, _, stderr -> Error { arguments; status; stderr }
  | exception Unix.Unix_error (error, _, _) ->
      Error (not_started arguments error)

external socket_pair : unit -> Unix.file_descr * Unix.file_descr
  = "sinter_changes_socket_pair"

external send : Unix.file_descr -> string -> unit = "sinter_changes_send"

type batch = {
  pid : int;
  requests : Unix.file_descr;
  answers : in_channel;
  arguments : string list;
}

let batch_arguments = [ "cat-file"; "--batch-command" ]

let start_batch t =
  match
    let null =
      Unix.openfile "/dev/null" [ Unix.O_RDWR; Unix.O_CLOEXEC ] Int.zero
    in
    Fun.protect
      ~finally:(fun () -> Unix.close null)
      (fun () ->
        let in_w, in_r = socket_pair () in
        let out_r, out_w =
          guarded
            (fun () -> closing [ in_w; in_r ])
            (fun () -> Unix.pipe ~cloexec:true ())
        in
        let pid =
          Fun.protect
            ~finally:(fun () -> closing [ in_r; out_w ])
            (fun () ->
              guarded
                (fun () -> closing [ in_w; out_r ])
                (fun () ->
                  spawn t batch_arguments ~stdin:in_r ~stdout:out_w ~stderr:null))
        in
        {
          pid;
          requests = in_w;
          answers = Unix.in_channel_of_descr out_r;
          arguments = batch_arguments;
        })
  with
  | batch -> Ok batch
  | exception Unix.Unix_error (error, _, _) ->
      Error (not_started batch_arguments error)

let broken batch detail =
  Error
    { arguments = batch.arguments; status = Unix.WEXITED 128; stderr = detail }

let ask batch command =
  match
    send batch.requests (command ^ "\n");
    input_line batch.answers
  with
  | line -> Ok line
  | exception Unix.Unix_error (error, _, _) ->
      broken batch (Unix.error_message error)
  | exception Sys_error detail -> broken batch detail
  | exception End_of_file -> broken batch "the process ended"

let take batch size =
  match
    let bytes = really_input_string batch.answers size in
    ignore (input_char batch.answers);
    bytes
  with
  | bytes -> Ok bytes
  | exception Sys_error detail -> broken batch detail
  | exception End_of_file -> broken batch "the process ended"

let close batch =
  (try Unix.close batch.requests with Unix.Unix_error _ -> ());
  close_in_noerr batch.answers;
  ignore (wait batch.pid)
