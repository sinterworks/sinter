(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** A model of the directory tree of a working tree, as a reader sees it when it
    follows no symbolic link.

    A producer builds the model: the vector check of the design [changes@r1]
    from the vector forms, and {!Repository} from the file system. Each part of
    the model is a function that the consumer calls when it needs that part, so
    a consumer reads only the directories and files that it needs. The
    ['content] is what a regular file gives, and ['e] is the error of the
    producer. *)

(** A file of the directory tree. *)
type ('content, 'e) node =
  | Directory of (unit -> (('content, 'e) entry list, 'e) result)
      (** a directory, with a function that gives its entries other than [.] and
          [..], each once, in an order that this interface does not fix *)
  | Regular_file of {
      executable : bool;
          (** the owner execute bit ([S_IXUSR]) of the file is set *)
      content : unit -> ('content, 'e) result;
          (** a function that gives the content *)
    }  (** a regular file *)
  | Symbolic_link of (unit -> (string, 'e) result)
      (** a symbolic link, with a function that gives its target bytes, read
          without following the link *)
  | Other_kind  (** a file of any other kind, such as a FIFO special file *)

and ('content, 'e) entry = {
  name : string;  (** the entry name, a byte sequence with no byte [/] *)
  ignored : bool;
      (** the byte path of the entry is ignored by the ignore patterns that
          apply in its directory ({!Ignore.ignored}), with [is_directory] true
          for a directory; a consumer treats every entry under an ignored
          directory as ignored too *)
  node : ('content, 'e) node;  (** the file of the entry *)
}
(** An entry of a directory. *)
