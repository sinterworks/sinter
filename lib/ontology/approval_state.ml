(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Kind_word = Sinter_identifiers.Kind_word

type t = Approved | Declined | Neither

let to_string = function
  | Approved -> "approved"
  | Declined -> "declined"
  | Neither -> "neither"

let of_string = function
  | "approved" -> Some Approved
  | "declined" -> Some Declined
  | "neither" -> Some Neither
  | _ -> None

type states = { own : t; state : t }

(* @cites {ontology#approval-state@r1, approval#subject-state@r1}
   An item of a kind that needs approval is approved when its latest counting
   judgments are all approvals, declined when they are all declines, and
   neither when there is none or they conflict. An item of another kind is
   approved directly. *)
let own_state ~approval_kinds ~statements items i =
  if not (List.mem (Tree_items.kind items i) approval_kinds) then Approved
  else
    let latest =
      Statements.latest statements
        (Object.content_id (Tree_items.get items i).object_)
    in
    let all p = List.for_all (fun o -> p (Object.view o)) latest in
    if latest = [] then Neither
    else if all (function Object.Approval _ -> true | _ -> false) then Approved
    else if all (function Object.Decline _ -> true | _ -> false) then Declined
    else Neither

(* @satisfies ontology#compute-states-from-artifacts@r1
   The states are a function of the items, the statements, and the bound
   approval kinds only. *)
(* @cites {ontology#{approval-state@r1, containment@r1}, approval#subject-state@r1}
   A design or a specification is approved when its own subject of approval
   is approved and every item that it holds is approved, declined when its own
   subject of approval is declined, and neither otherwise. A specification
   holds no design or specification, so the states of the items that a
   specification holds are their own states. After the specifications take
   their states, the items that a design holds all have their final states. *)
let compute ~approval_kinds ~statements items =
  let approval_kinds = List.sort_uniq compare approval_kinds in
  let n = Tree_items.length items in
  let own = Array.init n (own_state ~approval_kinds ~statements items) in
  let state = Array.copy own in
  let held_approved = Array.make n true in
  let mark holder i =
    match holder with
    | Some h -> if state.(i) <> Approved then held_approved.(h) <- false
    | None -> ()
  in
  let conjoin i =
    match own.(i) with
    | Approved -> if held_approved.(i) then Approved else Neither
    | Declined -> Declined
    | Neither -> Neither
  in
  let items_of kinds =
    List.filter
      (fun i -> List.mem (Tree_items.kind items i) kinds)
      (List.init n Fun.id)
  in
  let leaves = items_of Kind_word.[ Schema; Req; Atom; Term ] in
  let specs = items_of [ Kind_word.Spec ] in
  let designs = items_of [ Kind_word.Design ] in
  List.iter (fun i -> mark (Tree_items.get items i).specification i) leaves;
  List.iter (fun s -> state.(s) <- conjoin s) specs;
  List.iter (fun i -> mark (Tree_items.get items i).design i) (leaves @ specs);
  List.iter (fun d -> state.(d) <- conjoin d) designs;
  Array.init n (fun i -> { own = own.(i); state = state.(i) })

module Record = struct
  type state = t

  type t = {
    tree : string;
    content_id : Content_id.t;
    kind : Kind_word.t;
    name : Sinter_text.Text.t;
    own_state : state;
    state : state;
  }

  (* @cites ontology#object-kind@r1
     A record names a declared item: its content ID has the object kind of its
     kind, and its name fits that kind. *)
  let names_declared_item r =
    Codec.declared_id r.kind r.content_id
    && Rules.name_fits_kind r.kind (Sinter_text.Text.encode r.name)

  let to_json r =
    if
      not
        (Sinter_identifiers.Slug_form.is_segment r.tree && names_declared_item r)
    then invalid_arg "Approval_state.Record.to_json: the record does not fit"
    else
      Rules.object_of
        [
          ("tree", Rules.string r.tree);
          ("content-id", Content_id.to_json r.content_id);
          ("kind", Rules.string (Kind_word.to_string r.kind));
          ("name", Sinter_json.string r.name);
          ("own-state", Rules.string (to_string r.own_state));
          ("state", Rules.string (to_string r.state));
        ]

  let state_word =
    Sinter_json.Decode.check
      (fun t ->
        match of_string (Sinter_text.Text.encode t) with
        | Some s -> Ok s
        | None -> Error "not an approval state")
      Sinter_json.Decode.string

  let decoder =
    let open Sinter_json.Decode in
    check
      (fun r ->
        if names_declared_item r then Ok r
        else Error "the record names no declared item of its kind")
      (object_
         (let+ tree = required "tree" Codec.slot
          and+ content_id = required "content-id" Codec.content_id
          and+ kind = required "kind" Codec.kind_word
          and+ name = required "name" Codec.text
          and+ own_state = required "own-state" state_word
          and+ state = required "state" state_word in
          { tree; content_id; kind; name; own_state; state }))

  let of_json value = Codec.run decoder value
end
