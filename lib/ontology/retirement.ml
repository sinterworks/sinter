(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

module Kind_word = Sinter_identifiers.Kind_word

type status = {
  deprecated_self : bool;
  deprecated_effective : bool;
  on_cycle : bool;
  in_force : bool;
}

type t = { statuses : status array; effective : (int * int) list }

(* @cites ontology#retired-item@r1
   An item is on a cycle of `supersedes` edges when its strongly connected
   component over the fitting edges holds another item, or when an edge leads
   from the item to itself. Kosaraju's search finds the components: a first
   depth-first search lists the items in the reverse order in which the search
   finishes them, and a second search over the reversed edges then collects one
   component from each item that no earlier component holds. Both searches
   keep their own stacks, so their stack space does not grow with the length
   of a chain. *)
let on_cycles n edges =
  let successors = Array.make n [] in
  let predecessors = Array.make n [] in
  List.iter
    (fun (s, c) ->
      successors.(s) <- c :: successors.(s);
      predecessors.(c) <- s :: predecessors.(c))
    edges;
  let visited = Array.make n false in
  let enter frames v =
    if visited.(v) then frames
    else (
      visited.(v) <- true;
      (v, successors.(v)) :: frames)
  in
  let finished = ref [] in
  let rec search = function
    | [] -> ()
    | (v, w :: rest) :: frames -> search (enter ((v, rest) :: frames) w)
    | (v, []) :: frames ->
        finished := v :: !finished;
        search frames
  in
  for v = 0 to n - 1 do
    search (enter [] v)
  done;
  let collected = Array.make n false in
  let push stack v =
    if collected.(v) then stack
    else (
      collected.(v) <- true;
      v :: stack)
  in
  let rec collect members = function
    | [] -> members
    | v :: stack ->
        collect (v :: members) (List.fold_left push stack predecessors.(v))
  in
  let cycle = Array.make n false in
  List.iter
    (fun root ->
      let members = collect [] (push [] root) in
      if List.compare_length_with members 1 > 0 then
        List.iter (fun v -> cycle.(v) <- true) members)
    !finished;
  List.iter (fun (s, c) -> if s = c then cycle.(s) <- true) edges;
  cycle

let holders items i =
  let item = Tree_items.get items i in
  List.filter_map Fun.id [ item.design; item.specification ]

(* @satisfies ontology#compute-states-from-artifacts@r1
   The statuses are a function of the items, the approved items, and the set
   of `supersedes` edges only; the order of the edges changes nothing. *)
(* @cites ontology#{
       deprecated-item@r1, effective-supersedes-edge@r1, retired-item@r1,
       containment@r1,
   }
   An edge is effective when it fits its kind, its source is approved, and
   neither its source nor an item that holds the source is deprecated; whether
   its source is retired does not matter. An item is retired when it is
   deprecated, when an effective edge cites it and it is on no cycle, or when
   its design or specification is retired. A specification belongs to the
   design of every item that it holds, so the design and the specification of
   an item decide the retirement that the item takes from its containers. *)
let compute items ~approved ~supersedes =
  let n = Tree_items.length items in
  let fitting =
    List.sort_uniq compare
      (List.filter
         (fun (s, c) ->
           Citation.fits Supersedes
             ~source:(Citation.Declared (Tree_items.kind items s))
             ~cited:(Citation.Declared_item (Tree_items.kind items c)))
         supersedes)
  in
  let deprecated_self = Array.init n (Tree_items.deprecated items) in
  let deprecated_effective =
    Array.init n (fun i ->
        List.exists (fun h -> deprecated_self.(h)) (i :: holders items i))
  in
  let effective =
    List.filter
      (fun (s, _) -> (not deprecated_effective.(s)) && approved s)
      fitting
  in
  let cycle = on_cycles n fitting in
  let superseded = Array.make n false in
  List.iter
    (fun (_, c) -> if not cycle.(c) then superseded.(c) <- true)
    effective;
  let retired_alone i = deprecated_self.(i) || superseded.(i) in
  let statuses =
    Array.init n (fun i ->
        {
          deprecated_self = deprecated_self.(i);
          deprecated_effective = deprecated_effective.(i);
          on_cycle = cycle.(i);
          in_force = not (List.exists retired_alone (i :: holders items i));
        })
  in
  { statuses; effective }

let status r i = r.statuses.(i)
let effective r = r.effective

module Record = struct
  type t =
    | Item of {
        tree : string;
        content_id : Content_id.t;
        kind : Kind_word.t;
        name : Sinter_text.Text.t;
        state : Approval_state.t;
        deprecated : bool;
        in_force : bool;
      }
    | Effective_supersedes of {
        tree : string;
        source_id : Content_id.t;
        cited_id : Content_id.t;
      }

  let declared_kind id =
    List.find_opt (fun kind -> Codec.declared_id kind id) Kind_word.all

  (* @cites {ontology#object-kind@r1, ontology#supersedes-edge@r1}
     An item record names a declared item of its kind. An effective edge
     record names a source and a cited item of one declared-item kind. *)
  let names_declared_item ~content_id ~kind ~name =
    Codec.declared_id kind content_id
    && Rules.name_fits_kind kind (Sinter_text.Text.encode name)

  let joins_one_kind ~source_id ~cited_id =
    match (declared_kind source_id, declared_kind cited_id) with
    | Some a, Some b -> a = b
    | _ -> false

  let fits = function
    | Item r ->
        Sinter_identifiers.Slug_form.is_segment r.tree
        && names_declared_item ~content_id:r.content_id ~kind:r.kind
             ~name:r.name
    | Effective_supersedes r ->
        Sinter_identifiers.Slug_form.is_segment r.tree
        && joins_one_kind ~source_id:r.source_id ~cited_id:r.cited_id

  let encode = function
    | Item r ->
        Rules.object_of
          [
            ("record", Rules.string "item");
            ("tree", Rules.string r.tree);
            ("content-id", Content_id.to_json r.content_id);
            ("kind", Rules.string (Kind_word.to_string r.kind));
            ("name", Sinter_json.string r.name);
            ("state", Rules.string (Approval_state.to_string r.state));
            ("deprecated", Sinter_json.boolean r.deprecated);
            ("in-force", Sinter_json.boolean r.in_force);
          ]
    | Effective_supersedes r ->
        Rules.object_of
          [
            ("record", Rules.string "effective-supersedes");
            ("tree", Rules.string r.tree);
            ("source-id", Content_id.to_json r.source_id);
            ("cited-id", Content_id.to_json r.cited_id);
          ]

  let to_json record =
    if fits record then encode record
    else invalid_arg "Retirement.Record.to_json: the record does not fit"

  let state_word =
    Sinter_json.Decode.check
      (fun t ->
        match Approval_state.of_string (Sinter_text.Text.encode t) with
        | Some s -> Ok s
        | None -> Error "not an approval state")
      Sinter_json.Decode.string

  let item =
    let open Sinter_json.Decode in
    check
      (fun (tree, content_id, kind, name, state, deprecated, in_force) ->
        if names_declared_item ~content_id ~kind ~name then
          Ok
            (Item { tree; content_id; kind; name; state; deprecated; in_force })
        else Error "the record names no declared item of its kind")
      (object_
         (let+ _ = required "record" value
          and+ tree = required "tree" Codec.slot
          and+ content_id = required "content-id" Codec.content_id
          and+ kind = required "kind" Codec.kind_word
          and+ name = required "name" Codec.text
          and+ state = required "state" state_word
          and+ deprecated = required "deprecated" boolean
          and+ in_force = required "in-force" boolean in
          (tree, content_id, kind, name, state, deprecated, in_force)))

  let effective_supersedes =
    let open Sinter_json.Decode in
    check
      (fun (tree, source_id, cited_id) ->
        if joins_one_kind ~source_id ~cited_id then
          Ok (Effective_supersedes { tree; source_id; cited_id })
        else Error "the edge joins no two declared items of one kind")
      (object_
         (let+ _ = required "record" value
          and+ tree = required "tree" Codec.slot
          and+ source_id = required "source-id" Codec.content_id
          and+ cited_id = required "cited-id" Codec.content_id in
          (tree, source_id, cited_id)))

  let of_json value =
    match Codec.run (Sinter_json.Decode.member "record" Codec.text) value with
    | Some word -> (
        match Sinter_text.Text.encode word with
        | "item" -> Codec.run item value
        | "effective-supersedes" -> Codec.run effective_supersedes value
        | _ -> None)
    | None -> None
end
