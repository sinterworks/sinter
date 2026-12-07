(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

open Sinter_text
open Sinter_paths
open Sinter_identifiers
open Sinter_ontology
open Sinter_documents_extract
module Path_map = Map.Make (Path)
module String_map = Map.Make (String)
module Int_map = Map.Make (Int)
module Int_set = Set.Make (Int)

module Example_key_map = Map.Make (struct
  type t = int * int

  let compare (a1, a2) (b1, b2) =
    let c = Int.compare a1 b1 in
    if c <> 0 then c else Int.compare a2 b2
end)

module Canon_edge_map = Map.Make (struct
  type t = Content_id.t * Citation.kind * Content_id.t

  let kind_str = function
    | Citation.Cites -> "cites"
    | Citation.Satisfies -> "satisfies"
    | Citation.Verifies -> "verifies"
    | Citation.Refines -> "refines"
    | Citation.Supersedes -> "supersedes"

  let compare (s1, k1, t1) (s2, k2, t2) =
    let c1 = Content_id.compare s1 s2 in
    if c1 <> 0 then c1
    else
      let c2 = String.compare (kind_str k1) (kind_str k2) in
      if c2 <> 0 then c2 else Content_id.compare t1 t2
end)

type error = Repeated_path of Path.t | Markdown_limit of Markdown_norm.limit
type read_file = { path : Path.t; reader_index : int; readable : bool }

type declared_item = {
  index : int;
  kind : Kind_word.t;
  name : Text.t;
  file : Path.t;
  label : Text.t option;
  at : Lines.position;
  after : Lines.position;
  declaration_span : Text.slice;
  extent : Text.slice list;
  design : int option;
  specification : int option;
  slug_owner : bool;
  deprecated : bool;
  object_ : Object.t;
}

type example = { of_item : int; index : int; object_ : Object.t }

type test = {
  index : int;
  file_index : int;
  test_id : Text.t;
  file : Path.t;
  kind : Code_parse.test_kind;
  name : Code_parse.name_path;
  code : Text.slice;
  at : Lines.position;
  after : Lines.position;
  enclosing_suites : int list;
  enclosing_suite_ids : Text.t list;
  comments : Text.slice list;
}

type site = { index : int; file : Path.t; lines : Text.slice list }

type edge_source =
  | Source_item of int
  | Source_example of { of_item : int; index : int }
  | Source_test of int
  | Source_site of int

type edge_cited = Cited_item of int | Cited_external of Text.t

type edge = {
  kind : Citation.kind;
  file : Path.t;
  at : Lines.position;
  after : Lines.position;
  span : Text.slice;
  target : Content_id.t;
  target_name : Text.t option;
  target_label : Text.t option;
  source : edge_source option;
  cited : edge_cited option;
  fits : bool;
  subject : Sinter_findings.Subject.t;
}

type status_tag = {
  file : Path.t;
  at : Lines.position;
  word : Tag_word.t;
  standing_in : edge_source option;
}

type extern_directive = {
  file : Path.t;
  at : Lines.position;
  owner : int;
  kind_word : Kind_word.t;
  part_name : Text.t;
  valid : bool;
}

type ack = {
  file : Path.t;
  at : Lines.position;
  after : Lines.position;
  span : Text.slice;
  finding_class : Sinter_findings.Class_slug.t;
  subject : Sinter_findings.Subject.t;
  hash_prefix : Text.t;
}

type raw_finding = {
  class_slug : Sinter_findings.Class_slug.t;
  subject : Sinter_findings.Subject.t;
  location : Sinter_findings.Location.t option;
  message : Sinter_findings.Message.t;
}

type t = {
  read_files : read_file list;
  items : declared_item list;
  examples : example list;
  tests : test list;
  sites : site list;
  edges : edge list;
  status_tags : status_tag list;
  extern_directives : extern_directive list;
  acks : ack list;
  file_findings : raw_finding list;
  tree_findings : raw_finding list;
}

let ( let* ) = Result.bind
let cls_parse_error = Tree_helpers.class_slug_of_string "parse-error"
let cls_typo_tag = Tree_helpers.class_slug_of_string "typo-tag"
let cls_ignored_tag = Tree_helpers.class_slug_of_string "ignored-tag"
let cls_invalid_target = Tree_helpers.class_slug_of_string "invalid-target"
let cls_duplicate = Tree_helpers.class_slug_of_string "duplicate"
let cls_dangling = Tree_helpers.class_slug_of_string "dangling"
let cls_invalid_edge = Tree_helpers.class_slug_of_string "invalid-edge"

let cls_misplaced_decl =
  Tree_helpers.class_slug_of_string "misplaced-declaration"

let cls_extern_mismatch = Tree_helpers.class_slug_of_string "extern-mismatch"

let citation_kind_of_tag_word = function
  | Tag_word.Cites -> Citation.Cites
  | Tag_word.Satisfies -> Citation.Satisfies
  | Tag_word.Verifies -> Citation.Verifies
  | Tag_word.Refines -> Citation.Refines
  | Tag_word.Supersedes -> Citation.Supersedes
  | _ -> invalid_arg "expected citation tag word"

let edge_kind_of_citation_kind = function
  | Citation.Cites -> Edge.Cites
  | Citation.Satisfies -> Edge.Satisfies
  | Citation.Verifies -> Edge.Verifies
  | Citation.Refines -> Edge.Refines
  | Citation.Supersedes -> Edge.Supersedes

let citation_kind_to_string = function
  | Citation.Cites -> "cites"
  | Citation.Satisfies -> "satisfies"
  | Citation.Verifies -> "verifies"
  | Citation.Refines -> "refines"
  | Citation.Supersedes -> "supersedes"

let is_part_kind = function
  | Kind_word.Req | Kind_word.Schema | Kind_word.Atom | Kind_word.Term -> true
  | Kind_word.Design | Kind_word.Spec | Kind_word.Decision -> false

let is_design_member_kind = function
  | Kind_word.Spec | Kind_word.Req | Kind_word.Schema | Kind_word.Atom
  | Kind_word.Term ->
      true
  | Kind_word.Design | Kind_word.Decision -> false

type refines_group = Design_group | Schema_group | Decision_group

let refines_group = function
  | Kind_word.Design | Kind_word.Spec | Kind_word.Req -> Design_group
  | Kind_word.Schema | Kind_word.Atom | Kind_word.Term -> Schema_group
  | Kind_word.Decision -> Decision_group

let source_permitted_by_kind kind src_opt =
  match (kind, src_opt) with
  | Citation.Cites, Some _ -> true
  | ( Citation.Satisfies,
      Some (Citation.Declared _ | Citation.Test | Citation.Site) ) ->
      true
  | Citation.Verifies, Some Citation.Test -> true
  | (Citation.Refines | Citation.Supersedes), Some (Citation.Declared _) -> true
  | _ -> false

let cited_permitted_by_kind kind src_opt cited =
  match (kind, src_opt, cited) with
  | Citation.Cites, _, _ -> true
  | ( (Citation.Satisfies | Citation.Verifies),
      _,
      Citation.Declared_item (Kind_word.Req | Kind_word.Schema) ) ->
      true
  | Citation.Refines, Some (Citation.Declared sk), Citation.Declared_item ck ->
      refines_group sk = refines_group ck
  | Citation.Supersedes, Some (Citation.Declared sk), Citation.Declared_item ck
    ->
      sk = ck
  | _ -> false

let kind_word_states kw cited =
  match (kw, cited) with
  | Kind_word.Design, Citation.Declared_item Kind_word.Design -> true
  | Kind_word.Spec, (Citation.Declared_item Kind_word.Spec | Citation.External)
    ->
      true
  | Kind_word.Req, Citation.Declared_item Kind_word.Req -> true
  | Kind_word.Schema, Citation.Declared_item Kind_word.Schema -> true
  | Kind_word.Atom, Citation.Declared_item Kind_word.Atom -> true
  | Kind_word.Term, (Citation.Declared_item Kind_word.Term | Citation.External)
    ->
      true
  | Kind_word.Decision, Citation.Declared_item Kind_word.Decision -> true
  | _ -> false

let part_name_of_resolved_name s =
  match String.index_opt s '#' with
  | Some i -> String.sub s (i + 1) (String.length s - i - 1)
  | None -> s

let compare_raw_finding a b =
  let c = Sinter_findings.Class_slug.compare a.class_slug b.class_slug in
  if c <> 0 then c else Sinter_findings.Subject.compare a.subject b.subject

let union_find_groups n edges =
  let parent = Array.init n Fun.id in
  let rec find x = if parent.(x) = x then x else find parent.(x) in
  let unite a b =
    let ra = find a and rb = find b in
    if ra <> rb then parent.(rb) <- ra
  in
  List.iter (fun (a, b) -> unite a b) edges;
  let groups = ref Int_map.empty in
  for i = 0 to n - 1 do
    let r = find i in
    let prev = Option.value ~default:[] (Int_map.find_opt r !groups) in
    groups := Int_map.add r (i :: prev) !groups
  done;
  List.map (fun (_, members) -> List.rev members) (Int_map.bindings !groups)

type decl_work = {
  item_idx : int;
  file_idx : int;
  file : File_extraction.t;
  decl : File_extraction.declaration;
  decl_lines : Line_set.t;
  raw_extent : Line_set.t;
  scope : Line_set.t option;
  example_line_sets : (int * Line_set.t) list;
  mutable is_top_level_spec : bool;
  mutable design : int option;
  mutable specification : int option;
  mutable resolved_name : string;
  mutable extent : Line_set.t;
  mutable hashed_lines : Line_set.t;
}

let analyze files =
  let sorted_files =
    List.sort
      (fun a b ->
        Path.compare (File_extraction.path a) (File_extraction.path b))
      files
  in
  let rec find_dup = function
    | a :: (b :: _ as rest) ->
        if Path.equal (File_extraction.path a) (File_extraction.path b) then
          Some (File_extraction.path a)
        else find_dup rest
    | _ -> None
  in
  match find_dup sorted_files with
  | Some p -> Error (Repeated_path p)
  | None -> (
      let file_arr = Array.of_list sorted_files in
      let n_files = Array.length file_arr in
      let read_files =
        Array.to_list
          (Array.map
             (fun f ->
               {
                 path = File_extraction.path f;
                 reader_index = File_extraction.reader_index f;
                 readable = File_extraction.is_readable f;
               })
             file_arr)
      in
      let file_findings =
        let acc = ref [] in
        Array.iter
          (fun f ->
            List.iter
              (fun (ff : File_extraction.file_finding) ->
                let class_slug =
                  match ff.class_ with
                  | File_extraction.Parse_error -> cls_parse_error
                  | File_extraction.Typo_tag -> cls_typo_tag
                  | File_extraction.Ignored_tag -> cls_ignored_tag
                in
                acc :=
                  {
                    class_slug;
                    subject = ff.subject;
                    location = Some ff.location;
                    message = ff.message;
                  }
                  :: !acc)
              (File_extraction.file_findings f))
          file_arr;
        List.sort compare_raw_finding !acc
      in
      let all_tests_rev = ref [] in
      let file_tests_info = Array.make n_files [] in
      let next_test_idx = ref 1 in
      for fi = 0 to n_files - 1 do
        let f = file_arr.(fi) in
        let f_tests = File_extraction.tests f in
        let base_idx = !next_test_idx in
        let file_str = Text.encode (Path.to_text (File_extraction.path f)) in
        let built =
          List.map
            (fun (ft : File_test.t) ->
              let global_idx = !next_test_idx in
              incr next_test_idx;
              let test_id =
                Tree_helpers.text_of_valid_utf8
                  (file_str ^ "#" ^ string_of_int ft.index)
              in
              let enclosing_suites =
                List.map
                  (fun local_i -> base_idx + local_i - 1)
                  ft.enclosing_suites
              in
              let enclosing_suite_ids =
                List.map
                  (fun local_i ->
                    Tree_helpers.text_of_valid_utf8
                      (file_str ^ "#" ^ string_of_int local_i))
                  ft.enclosing_suites
              in
              let t_rec =
                {
                  index = global_idx;
                  file_index = ft.index;
                  test_id;
                  file = ft.file;
                  kind = ft.kind;
                  name = ft.name;
                  code = ft.code;
                  at = ft.at;
                  after = ft.after;
                  enclosing_suites;
                  enclosing_suite_ids;
                  comments = ft.comments;
                }
              in
              all_tests_rev := t_rec :: !all_tests_rev;
              ( global_idx,
                ft.code,
                List.map Line_set.of_list ft.comment_file_lines ))
            f_tests
        in
        file_tests_info.(fi) <- built
      done;
      let tests = List.rev !all_tests_rev in
      let raw_decls =
        let acc = ref [] in
        for fi = 0 to n_files - 1 do
          let f = file_arr.(fi) in
          List.iter
            (fun (d : File_extraction.declaration) -> acc := (fi, f, d) :: !acc)
            (File_extraction.declarations f)
        done;
        List.sort
          (fun (fi1, _, (d1 : File_extraction.declaration))
               (fi2, _, (d2 : File_extraction.declaration)) ->
            let c = Int.compare fi1 fi2 in
            if c <> 0 then c
            else Tree_helpers.compare_position d1.span.at d2.span.at)
          !acc
      in
      let decl_arr =
        Array.of_list
          (List.mapi
             (fun i (fi, f, (d : File_extraction.declaration)) ->
               {
                 item_idx = i + 1;
                 file_idx = fi;
                 file = f;
                 decl = d;
                 decl_lines = Line_set.of_list d.file_lines;
                 raw_extent = Line_set.of_list d.raw_extent;
                 scope = Option.map Line_set.of_list d.scope;
                 example_line_sets =
                   List.map
                     (fun (ex : File_extraction.example_block) ->
                       (ex.index, Line_set.of_list ex.lines))
                     d.example_blocks;
                 is_top_level_spec = false;
                 design = None;
                 specification = None;
                 resolved_name = "";
                 extent = Line_set.empty;
                 hashed_lines = Line_set.empty;
               })
             raw_decls)
      in
      let n_items = Array.length decl_arr in
      let file_decls = Array.make n_files [] in
      for i = n_items - 1 downto 0 do
        let dw = decl_arr.(i) in
        file_decls.(dw.file_idx) <- dw :: file_decls.(dw.file_idx)
      done;
      let file_design_scopes =
        Array.init n_files (fun fi ->
            List.filter_map
              (fun dw ->
                match (dw.decl.kind, dw.scope) with
                | Kind_word.Design, Some sc -> Some (dw, sc)
                | _ -> None)
              file_decls.(fi))
      in
      let file_spec_scopes =
        Array.init n_files (fun fi ->
            List.filter_map
              (fun dw ->
                match (dw.decl.kind, dw.scope) with
                | Kind_word.Spec, Some sc -> Some (dw, sc)
                | _ -> None)
              file_decls.(fi))
      in
      let file_part_raw_extents =
        Array.init n_files (fun fi ->
            List.filter_map
              (fun dw ->
                if is_part_kind dw.decl.kind then Some (dw, dw.raw_extent)
                else None)
              file_decls.(fi))
      in
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        match dw.decl.kind with
        | Kind_word.Spec when Option.is_none dw.decl.part_name ->
            let in_design =
              List.exists
                (fun (_, sc) -> Line_set.subset dw.decl_lines sc)
                file_design_scopes.(dw.file_idx)
            in
            let in_other_spec =
              List.exists
                (fun (other, sc) ->
                  other.item_idx <> dw.item_idx
                  && Line_set.subset dw.decl_lines sc)
                file_spec_scopes.(dw.file_idx)
            in
            dw.is_top_level_spec <- (not in_design) && not in_other_spec
        | _ -> ()
      done;
      let shared_slug_map =
        let m = ref String_map.empty in
        for i = 0 to n_items - 1 do
          let dw = decl_arr.(i) in
          let counts =
            match dw.decl.kind with
            | Kind_word.Design | Kind_word.Decision -> true
            | Kind_word.Spec -> dw.is_top_level_spec
            | _ -> false
          in
          if counts then
            let prev =
              Option.value ~default:[] (String_map.find_opt dw.decl.slug !m)
            in
            m := String_map.add dw.decl.slug (dw :: prev) !m
        done;
        !m
      in
      let design_of_slug slug =
        match String_map.find_opt slug shared_slug_map with
        | Some [ dw ] when dw.decl.kind = Kind_word.Design -> Some dw
        | _ -> None
      in
      let top_spec_of_slug slug =
        match String_map.find_opt slug shared_slug_map with
        | Some [ dw ] when dw.is_top_level_spec -> Some dw
        | _ -> None
      in
      let scope_owner_of_slug slug =
        match design_of_slug slug with
        | Some _ as d -> d
        | None -> top_spec_of_slug slug
      in
      let home_container fi thing_lines =
        match Line_set.innermost file_design_scopes.(fi) thing_lines with
        | Some d -> Some d
        | None -> (
            let rule2 =
              match File_extraction.file_kind file_arr.(fi) with
              | File_extraction.Code -> (
                  match
                    Line_set.innermost file_part_raw_extents.(fi) thing_lines
                  with
                  | Some r when Option.is_some r.decl.part_name ->
                      scope_owner_of_slug r.decl.slug
                  | _ -> None)
              | File_extraction.Markdown -> None
            in
            match rule2 with
            | Some _ as c -> c
            | None -> (
                match Line_set.innermost file_spec_scopes.(fi) thing_lines with
                | Some s -> (
                    match s.decl.part_name with
                    | Some _ -> design_of_slug s.decl.slug
                    | None -> if s.is_top_level_spec then Some s else None)
                | None -> None))
      in
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        if is_design_member_kind dw.decl.kind then
          let d_opt =
            match dw.decl.part_name with
            | Some _ -> design_of_slug dw.decl.slug
            | None ->
                if Slug_form.is_segment dw.decl.slug then
                  match home_container dw.file_idx dw.decl_lines with
                  | Some h when h.decl.kind = Kind_word.Design -> Some h
                  | _ -> None
                else None
          in
          dw.design <- Option.map (fun d -> d.item_idx) d_opt
      done;
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        if is_part_kind dw.decl.kind then
          let s_opt =
            match dw.design with
            | Some d_idx -> (
                match
                  Line_set.innermost
                    file_spec_scopes.(dw.file_idx)
                    dw.decl_lines
                with
                | Some s when s.design = Some d_idx -> Some s
                | _ -> None)
            | None -> (
                match dw.decl.part_name with
                | Some _ -> top_spec_of_slug dw.decl.slug
                | None ->
                    if Slug_form.is_segment dw.decl.slug then
                      match
                        Line_set.innermost
                          file_spec_scopes.(dw.file_idx)
                          dw.decl_lines
                      with
                      | Some s when s.is_top_level_spec -> Some s
                      | _ -> None
                    else None)
          in
          dw.specification <- Option.map (fun s -> s.item_idx) s_opt
      done;
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        dw.resolved_name <-
          (match dw.decl.part_name with
          | Some part -> dw.decl.slug ^ "#" ^ part
          | None -> (
              match dw.design with
              | Some d_idx ->
                  decl_arr.(d_idx - 1).decl.slug ^ "#" ^ dw.decl.slug
              | None -> (
                  match dw.specification with
                  | Some s_idx ->
                      decl_arr.(s_idx - 1).decl.slug ^ "#" ^ dw.decl.slug
                  | None -> dw.decl.slug)))
      done;
      let belongs_to child parent =
        match parent.decl.kind with
        | Kind_word.Design -> child.design = Some parent.item_idx
        | Kind_word.Spec -> child.specification = Some parent.item_idx
        | _ -> false
      in
      let compute_extent_for dw =
        let same_file = file_decls.(dw.file_idx) in
        let base =
          List.fold_left
            (fun acc other ->
              if
                other.item_idx <> dw.item_idx
                && (not (belongs_to other dw))
                && Line_set.subset other.raw_extent dw.raw_extent
              then Line_set.diff acc other.raw_extent
              else acc)
            dw.raw_extent same_file
        in
        let with_children =
          List.fold_left
            (fun acc other ->
              if belongs_to other dw then Line_set.union acc other.extent
              else acc)
            base same_file
        in
        dw.extent <- with_children
      in
      for i = 0 to n_items - 1 do
        compute_extent_for decl_arr.(i)
      done;
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        if dw.decl.kind = Kind_word.Spec then compute_extent_for dw
      done;
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        if dw.decl.kind = Kind_word.Design then compute_extent_for dw
      done;
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        let ex_union =
          List.fold_left
            (fun acc (_, s) -> Line_set.union acc s)
            Line_set.empty dw.example_line_sets
        in
        let base =
          match dw.decl.kind with
          | Kind_word.Design | Kind_word.Spec ->
              List.fold_left
                (fun acc other ->
                  if belongs_to other dw then Line_set.diff acc other.extent
                  else acc)
                dw.extent file_decls.(dw.file_idx)
          | _ -> dw.extent
        in
        dw.hashed_lines <- Line_set.diff base ex_union
      done;
      let file_all_extent_lines =
        Array.init n_files (fun fi ->
            List.fold_left
              (fun acc dw -> Line_set.union acc dw.extent)
              Line_set.empty file_decls.(fi))
      in
      let raw_sites_rev = ref [] in
      for fi = 0 to n_files - 1 do
        let f = file_arr.(fi) in
        let ext_lines = file_all_extent_lines.(fi) in
        let fl_arr = File_extraction.file_lines f in
        let n_fl = Array.length fl_arr in
        match File_extraction.site_info f with
        | File_extraction.No_sites -> ()
        | File_extraction.Markdown_sites
            {
              first_markdown_line;
              heading_lines;
              text_line_of_file_line;
              seeds;
            } ->
            let seed_sets =
              List.filter_map
                (fun seed ->
                  let ss = Line_set.of_list seed in
                  match Line_set.elements ss with
                  | [] -> None
                  | first_seed_fl :: _ ->
                      if not (Line_set.disjoint ss ext_lines) then None
                      else
                        let sec_first =
                          List.fold_left
                            (fun acc hl ->
                              if hl <= first_seed_fl then hl else acc)
                            first_markdown_line heading_lines
                        in
                        let sec_last =
                          match
                            List.find_opt
                              (fun hl -> hl > sec_first)
                              heading_lines
                          with
                          | Some next_hl -> next_hl - 1
                          | None -> n_fl - 1
                        in
                        let rec build k acc =
                          if k > sec_last then acc
                          else
                            let acc =
                              if Line_set.mem k ext_lines then acc
                              else Line_set.add k acc
                            in
                            build (k + 1) acc
                        in
                        let lines = build sec_first Line_set.empty in
                        if Line_set.is_empty lines then None else Some lines)
                seeds
            in
            let sets_arr = Array.of_list seed_sets in
            let m = Array.length sets_arr in
            let text_line_owners = ref Int_map.empty in
            for si = 0 to m - 1 do
              List.iter
                (fun fl ->
                  match text_line_of_file_line.(fl) with
                  | None -> ()
                  | Some tl ->
                      let prev =
                        Option.value ~default:[]
                          (Int_map.find_opt tl !text_line_owners)
                      in
                      text_line_owners :=
                        Int_map.add tl (si :: prev) !text_line_owners)
                (Line_set.elements sets_arr.(si))
            done;
            let link_edges =
              Int_map.fold
                (fun _ owners acc ->
                  match owners with
                  | first :: rest ->
                      List.fold_left (fun a o -> (first, o) :: a) acc rest
                  | [] -> acc)
                !text_line_owners []
            in
            let groups = union_find_groups m link_edges in
            List.iter
              (fun grp ->
                let combined =
                  List.fold_left
                    (fun acc si -> Line_set.union acc sets_arr.(si))
                    Line_set.empty grp
                in
                match Line_set.elements combined with
                | first :: _ ->
                    raw_sites_rev :=
                      (fi, fl_arr.(first).Text.from, combined) :: !raw_sites_rev
                | [] -> ())
              groups
        | File_extraction.Code_sites { sequences } ->
            let kept =
              List.filter_map
                (fun (seq : File_extraction.code_site_sequence) ->
                  let has_outside =
                    List.exists
                      (fun seed ->
                        let ss = Line_set.of_list seed in
                        (not (Line_set.is_empty ss))
                        && Line_set.disjoint ss ext_lines)
                      seq.seeds
                  in
                  if not has_outside then None
                  else
                    let site_lines =
                      Line_set.diff (Line_set.of_list seq.file_lines) ext_lines
                    in
                    if Line_set.is_empty site_lines then None
                    else Some (site_lines, seq.text_lines))
                sequences
            in
            let kept_arr = Array.of_list kept in
            let m = Array.length kept_arr in
            let text_line_owners = ref Int_map.empty in
            for si = 0 to m - 1 do
              let _, tls = kept_arr.(si) in
              List.iter
                (fun tl ->
                  let prev =
                    Option.value ~default:[]
                      (Int_map.find_opt tl !text_line_owners)
                  in
                  text_line_owners :=
                    Int_map.add tl (si :: prev) !text_line_owners)
                tls
            done;
            let link_edges =
              Int_map.fold
                (fun _ owners acc ->
                  match owners with
                  | first :: rest ->
                      List.fold_left (fun a o -> (first, o) :: a) acc rest
                  | [] -> acc)
                !text_line_owners []
            in
            let groups = union_find_groups m link_edges in
            List.iter
              (fun grp ->
                let combined =
                  List.fold_left
                    (fun acc si -> Line_set.union acc (fst kept_arr.(si)))
                    Line_set.empty grp
                in
                match Line_set.elements combined with
                | first :: _ ->
                    raw_sites_rev :=
                      (fi, fl_arr.(first).Text.from, combined) :: !raw_sites_rev
                | [] -> ())
              groups
      done;
      let sorted_sites =
        List.sort
          (fun (fi1, start1, _) (fi2, start2, _) ->
            let c = Int.compare fi1 fi2 in
            if c <> 0 then c else Int.compare start1 start2)
          !raw_sites_rev
      in
      let file_sites = Array.make n_files [] in
      let sites =
        List.mapi
          (fun idx (fi, _, ls) ->
            let s_idx = idx + 1 in
            let f = file_arr.(fi) in
            let fl_arr = File_extraction.file_lines f in
            let slice_list =
              List.map (fun fl -> fl_arr.(fl)) (Line_set.elements ls)
            in
            file_sites.(fi) <- (s_idx, ls) :: file_sites.(fi);
            { index = s_idx; file = File_extraction.path f; lines = slice_list })
          sorted_sites
      in
      let file_item_extents =
        Array.init n_files (fun fi ->
            List.map (fun dw -> (dw, dw.extent)) file_decls.(fi))
      in
      let standing_in fi thing_lines =
        if Line_set.is_empty thing_lines then None
        else
          let part_holders =
            List.filter
              (fun (_, ext) -> Line_set.subset thing_lines ext)
              file_item_extents.(fi)
          in
          if part_holders <> [] then
            match Line_set.innermost part_holders thing_lines with
            | None -> None
            | Some dw -> (
                match
                  List.find_opt
                    (fun (_, ex_ls) -> Line_set.subset thing_lines ex_ls)
                    dw.example_line_sets
                with
                | Some (ex_idx, _) ->
                    Some
                      (Source_example { of_item = dw.item_idx; index = ex_idx })
                | None -> Some (Source_item dw.item_idx))
          else
            let covering_tests =
              List.filter
                (fun (_, _, comment_sets) ->
                  List.exists
                    (fun cs -> Line_set.subset thing_lines cs)
                    comment_sets)
                file_tests_info.(fi)
            in
            match covering_tests with
            | [ (tid, _, _) ] -> Some (Source_test tid)
            | _ -> (
                match
                  List.find_opt
                    (fun (_, s_ls) -> Line_set.subset thing_lines s_ls)
                    file_sites.(fi)
                with
                | Some (s_idx, _) -> Some (Source_site s_idx)
                | None -> None)
      in
      let status_tags_rev = ref [] in
      let item_deprecated = Array.make n_items false in
      for fi = 0 to n_files - 1 do
        let f = file_arr.(fi) in
        let path = File_extraction.path f in
        List.iter
          (fun (st : File_extraction.status_tag) ->
            let src = standing_in fi (Line_set.of_list st.file_lines) in
            (match (st.word, src) with
            | Tag_word.Deprecated, Some (Source_item item_idx) ->
                item_deprecated.(item_idx - 1) <- true
            | _ -> ());
            status_tags_rev :=
              {
                file = path;
                at = st.span.at;
                word = st.word;
                standing_in = src;
              }
              :: !status_tags_rev)
          (File_extraction.status_tags f)
      done;
      let status_tags =
        List.sort
          (fun (a : status_tag) (b : status_tag) ->
            let c = Path.compare a.file b.file in
            if c <> 0 then c else Tree_helpers.compare_position a.at b.at)
          !status_tags_rev
      in
      let file_link_home =
        Array.init n_files (fun fi ->
            let f = file_arr.(fi) in
            List.fold_left
              (fun acc (ic : File_extraction.inline_citation) ->
                let h =
                  Option.map
                    (fun dw -> dw.resolved_name)
                    (home_container fi (Line_set.of_list ic.file_lines))
                in
                Int_map.add ic.span.slice.from h acc)
              Int_map.empty
              (File_extraction.inline_citations f))
      in
      let item_citations = Array.make n_items [] in
      let example_cites = ref Example_key_map.empty in
      let raw_edges_rev = ref [] in
      let invalid_target_findings_rev = ref [] in
      for fi = 0 to n_files - 1 do
        let f = file_arr.(fi) in
        let path = File_extraction.path f in
        List.iter
          (fun (iv : File_extraction.invalid_input) ->
            invalid_target_findings_rev :=
              {
                class_slug = cls_invalid_target;
                subject = Tree_helpers.position_subject path iv.span.at;
                location = Some (Tree_helpers.location_of_span path iv.span);
                message =
                  Tree_helpers.message_of_string
                    "Tag line or inline citation has an invalid target.";
              }
              :: !invalid_target_findings_rev)
          (File_extraction.invalid_inputs f);
        List.iter
          (fun (cit : File_extraction.citation) ->
            let cit_fls = Line_set.of_list cit.file_lines in
            let src = standing_in fi cit_fls in
            let home =
              Option.map
                (fun dw -> dw.resolved_name)
                (home_container fi cit_fls)
            in
            let kind = citation_kind_of_tag_word cit.word in
            List.iter
              (fun (entry : File_extraction.citation_entry) ->
                let res = Targets.resolve ~home entry.target in
                if res.is_part_without_home then
                  invalid_target_findings_rev :=
                    {
                      class_slug = cls_invalid_target;
                      subject = Tree_helpers.position_subject path entry.span.at;
                      location =
                        Some (Tree_helpers.location_of_span path entry.span);
                      message =
                        Tree_helpers.message_of_string
                          "Part-only citation has no home container.";
                    }
                    :: !invalid_target_findings_rev;
                (match src with
                | Some (Source_item item_idx) ->
                    let e =
                      {
                        Edge.kind = edge_kind_of_citation_kind kind;
                        target = res.target_id;
                      }
                    in
                    item_citations.(item_idx - 1) <-
                      e :: item_citations.(item_idx - 1)
                | _ -> ());
                raw_edges_rev :=
                  (fi, path, kind, entry.span, src, res) :: !raw_edges_rev)
              cit.entries)
          (File_extraction.citations f);
        List.iter
          (fun (ic : File_extraction.inline_citation) ->
            let ic_fls = Line_set.of_list ic.file_lines in
            let src = standing_in fi ic_fls in
            let home =
              Option.map (fun dw -> dw.resolved_name) (home_container fi ic_fls)
            in
            let res = Targets.resolve ~home ic.target in
            if res.is_part_without_home then
              invalid_target_findings_rev :=
                {
                  class_slug = cls_invalid_target;
                  subject = Tree_helpers.position_subject path ic.span.at;
                  location = Some (Tree_helpers.location_of_span path ic.span);
                  message =
                    Tree_helpers.message_of_string
                      "Part-only inline citation has no home container.";
                }
                :: !invalid_target_findings_rev;
            (match src with
            | Some (Source_item item_idx) ->
                let e = { Edge.kind = Edge.Cites; target = res.target_id } in
                item_citations.(item_idx - 1) <-
                  e :: item_citations.(item_idx - 1)
            | Some (Source_example { of_item; index }) ->
                let key = (of_item, index) in
                let prev =
                  Option.value ~default:[]
                    (Example_key_map.find_opt key !example_cites)
                in
                example_cites :=
                  Example_key_map.add key (res.target_id :: prev) !example_cites
            | _ -> ());
            raw_edges_rev :=
              (fi, path, Citation.Cites, ic.span, src, res) :: !raw_edges_rev)
          (File_extraction.inline_citations f)
      done;
      let spec_children_names = Array.make n_items [] in
      for i = 0 to n_items - 1 do
        let dw = decl_arr.(i) in
        match dw.specification with
        | Some s_idx ->
            let nid = Targets.name_id dw.resolved_name in
            spec_children_names.(s_idx - 1) <-
              nid :: spec_children_names.(s_idx - 1)
        | None -> ()
      done;
      let build_canonical_objects () =
        let examples_rev = ref [] in
        let rec go i objs_rev =
          if i >= n_items then
            Ok (Array.of_list (List.rev objs_rev), List.rev !examples_rev)
          else
            let dw = decl_arr.(i) in
            let decl_home =
              Option.map
                (fun h -> h.resolved_name)
                (home_container dw.file_idx dw.decl_lines)
            in
            let resolve ~origin target =
              let home =
                match origin with
                | Some sl -> (
                    match
                      Int_map.find_opt sl.Text.from file_link_home.(dw.file_idx)
                    with
                    | Some h -> h
                    | None -> decl_home)
                | None -> decl_home
              in
              let res = Targets.resolve ~home target in
              Content_id.to_string res.target_id
            in
            let doc =
              match File_extraction.norm_doc dw.file with
              | Some d -> d
              | None ->
                  invalid_arg
                    "Tree.analyze: declaration-bearing file lacks \
                     normalization state"
            in
            let* text =
              Markdown_norm.normalize_item doc ~declaration_index:dw.decl.index
                ~hashed_file_lines:(Line_set.elements dw.hashed_lines)
                ~resolve
            in
            let name_text = Tree_helpers.text_of_valid_utf8 dw.resolved_name in
            let label_text =
              Option.map Tree_helpers.text_of_valid_utf8 dw.decl.revision
            in
            let obj =
              match
                Object.declared_item ~kind:dw.decl.kind ~name:name_text
                  ~label:label_text ~text ~deprecated:item_deprecated.(i)
                  ~items:spec_children_names.(i) ~citations:item_citations.(i)
              with
              | Some o -> o
              | None ->
                  invalid_arg
                    ("failed to build canonical object for " ^ dw.resolved_name)
            in
            let rec build_examples = function
              | [] -> Ok ()
              | (ex : File_extraction.example_block) :: ex_rest ->
                  let* ex_text =
                    Markdown_norm.normalize_example doc
                      ~declaration_index:dw.decl.index ~example_index:ex.index
                      ~resolve
                  in
                  let key = (dw.item_idx, ex.index) in
                  let cites =
                    Option.value ~default:[]
                      (Example_key_map.find_opt key !example_cites)
                  in
                  let ex_obj =
                    match
                      Object.example ~parent_name:name_text ~index:ex.index
                        ~text:ex_text ~cites
                    with
                    | Some o -> o
                    | None -> invalid_arg "failed to build canonical example"
                  in
                  examples_rev :=
                    {
                      of_item = dw.item_idx;
                      index = ex.index;
                      object_ = ex_obj;
                    }
                    :: !examples_rev;
                  build_examples ex_rest
            in
            let* () = build_examples dw.decl.example_blocks in
            go (i + 1) (obj :: objs_rev)
        in
        go 0 []
      in
      match build_canonical_objects () with
      | Error l -> Error (Markdown_limit l)
      | Ok (item_objs, examples) ->
          let example_obj_map =
            List.fold_left
              (fun m (ex : example) ->
                Example_key_map.add (ex.of_item, ex.index) ex.object_ m)
              Example_key_map.empty examples
          in
          let items =
            Array.to_list
              (Array.mapi
                 (fun i dw ->
                   let fl_arr = File_extraction.file_lines dw.file in
                   let extent_slices =
                     List.map
                       (fun fl -> fl_arr.(fl))
                       (Line_set.elements dw.extent)
                   in
                   {
                     index = dw.item_idx;
                     kind = dw.decl.kind;
                     name = Tree_helpers.text_of_valid_utf8 dw.resolved_name;
                     file = File_extraction.path dw.file;
                     label =
                       Option.map Tree_helpers.text_of_valid_utf8
                         dw.decl.revision;
                     at = dw.decl.span.at;
                     after = dw.decl.span.after;
                     declaration_span = dw.decl.span.slice;
                     extent = extent_slices;
                     design = dw.design;
                     specification = dw.specification;
                     slug_owner =
                       dw.decl.kind = Kind_word.Design || dw.is_top_level_spec;
                     deprecated = item_deprecated.(i);
                     object_ = item_objs.(dw.item_idx - 1);
                   })
                 decl_arr)
          in
          let exact_name_map =
            let m = ref String_map.empty in
            for i = 0 to n_items - 1 do
              let dw = decl_arr.(i) in
              let prev =
                Option.value ~default:[]
                  (String_map.find_opt dw.resolved_name !m)
              in
              m := String_map.add dw.resolved_name (dw.item_idx :: prev) !m
            done;
            !m
          in
          let canon_edge_occurrences = ref Canon_edge_map.empty in
          let resolved_edges_raw =
            List.map
              (fun ( _fi,
                     path,
                     kind,
                     (span : File_extraction.span),
                     src,
                     (res : Targets.resolved) ) ->
                let cited =
                  match res.external_ref with
                  | Some ext_ref -> Some (Cited_external ext_ref)
                  | None -> (
                      match res.target_name with
                      | Some tn -> (
                          match
                            String_map.find_opt (Text.encode tn) exact_name_map
                          with
                          | Some [ item_idx ] -> Some (Cited_item item_idx)
                          | _ -> None)
                      | None -> None)
                in
                let ont_source =
                  Option.map
                    (function
                      | Source_item idx ->
                          Citation.Declared decl_arr.(idx - 1).decl.kind
                      | Source_example _ -> Citation.Example
                      | Source_test _ -> Citation.Test
                      | Source_site _ -> Citation.Site)
                    src
                in
                let ont_cited =
                  Option.map
                    (function
                      | Cited_item idx ->
                          Citation.Declared_item decl_arr.(idx - 1).decl.kind
                      | Cited_external _ -> Citation.External)
                    cited
                in
                let fits =
                  match (ont_source, ont_cited) with
                  | Some s, Some c -> Citation.fits kind ~source:s ~cited:c
                  | _ -> false
                in
                let source_content_id =
                  match src with
                  | Some (Source_item idx) ->
                      Some (Object.content_id item_objs.(idx - 1))
                  | Some (Source_example { of_item; index }) ->
                      Option.map Object.content_id
                        (Example_key_map.find_opt (of_item, index)
                           example_obj_map)
                  | _ -> None
                in
                (match source_content_id with
                | Some scid ->
                    let key = (scid, kind, res.target_id) in
                    let prev =
                      Option.value ~default:[]
                        (Canon_edge_map.find_opt key !canon_edge_occurrences)
                    in
                    canon_edge_occurrences :=
                      Canon_edge_map.add key ((path, span) :: prev)
                        !canon_edge_occurrences
                | None -> ());
                let subject =
                  match source_content_id with
                  | Some scid ->
                      Tree_helpers.subject_of_string
                        (Content_id.to_string scid ^ " "
                        ^ citation_kind_to_string kind
                        ^ " "
                        ^ Content_id.to_string res.target_id)
                  | None -> Tree_helpers.position_subject path span.at
                in
                let edge_rec =
                  {
                    kind;
                    file = path;
                    at = span.at;
                    after = span.after;
                    span = span.slice;
                    target = res.target_id;
                    target_name = res.target_name;
                    target_label = res.target_label;
                    source = src;
                    cited;
                    fits;
                    subject;
                  }
                in
                (edge_rec, span, res, ont_source, ont_cited, source_content_id))
              (List.rev !raw_edges_rev)
          in
          let edges =
            List.sort
              (fun (a : edge) (b : edge) ->
                let c1 = Path.compare a.file b.file in
                if c1 <> 0 then c1 else Tree_helpers.compare_position a.at b.at)
              (List.map (fun (e, _, _, _, _, _) -> e) resolved_edges_raw)
          in
          let tree_findings_rev = ref !invalid_target_findings_rev in
          let object_edge_location key =
            match Canon_edge_map.find_opt key !canon_edge_occurrences with
            | Some [ (p, sp) ] -> Some (Tree_helpers.location_of_span p sp)
            | _ -> None
          in
          let dangling_canon_emitted = ref Canon_edge_map.empty in
          let invalid_edge_canon_emitted = ref Canon_edge_map.empty in
          List.iter
            (fun ( (e : edge),
                   (span : File_extraction.span),
                   (res : Targets.resolved),
                   ont_source,
                   ont_cited,
                   source_content_id ) ->
              (if Option.is_none e.cited && not res.is_part_without_home then
                 match source_content_id with
                 | Some scid ->
                     let key = (scid, e.kind, e.target) in
                     if not (Canon_edge_map.mem key !dangling_canon_emitted)
                     then (
                       dangling_canon_emitted :=
                         Canon_edge_map.add key () !dangling_canon_emitted;
                       tree_findings_rev :=
                         {
                           class_slug = cls_dangling;
                           subject = e.subject;
                           location = object_edge_location key;
                           message =
                             Tree_helpers.message_of_string
                               "Citation target names no unique declared item.";
                         }
                         :: !tree_findings_rev)
                 | None ->
                     tree_findings_rev :=
                       {
                         class_slug = cls_dangling;
                         subject = e.subject;
                         location =
                           Some (Tree_helpers.location_of_span e.file span);
                         message =
                           Tree_helpers.message_of_string
                             "Citation target names no unique declared item.";
                       }
                       :: !tree_findings_rev);
              let cond1 = not (source_permitted_by_kind e.kind ont_source) in
              let cond2 =
                match ont_cited with
                | None -> false
                | Some c -> not (cited_permitted_by_kind e.kind ont_source c)
              in
              let cond3 =
                match (ont_cited, res.written_kind) with
                | Some c, Some kw -> not (kind_word_states kw c)
                | _ -> false
              in
              match source_content_id with
              | Some scid ->
                  (if cond1 || cond2 then
                     let key = (scid, e.kind, e.target) in
                     if not (Canon_edge_map.mem key !invalid_edge_canon_emitted)
                     then (
                       invalid_edge_canon_emitted :=
                         Canon_edge_map.add key () !invalid_edge_canon_emitted;
                       tree_findings_rev :=
                         {
                           class_slug = cls_invalid_edge;
                           subject = e.subject;
                           location = object_edge_location key;
                           message =
                             Tree_helpers.message_of_string
                               "Citation edge kind does not permit this source \
                                or cited item.";
                         }
                         :: !tree_findings_rev));
                  if cond3 then
                    tree_findings_rev :=
                      {
                        class_slug = cls_invalid_edge;
                        subject = Tree_helpers.position_subject e.file span.at;
                        location =
                          Some (Tree_helpers.location_of_span e.file span);
                        message =
                          Tree_helpers.message_of_string
                            "Written kind word does not match the cited item's \
                             kind.";
                      }
                      :: !tree_findings_rev
              | None ->
                  if cond1 || cond2 || cond3 then
                    tree_findings_rev :=
                      {
                        class_slug = cls_invalid_edge;
                        subject = Tree_helpers.position_subject e.file span.at;
                        location =
                          Some (Tree_helpers.location_of_span e.file span);
                        message =
                          Tree_helpers.message_of_string
                            "Citation edge is not permitted for its source, \
                             cited item, or written kind word.";
                      }
                      :: !tree_findings_rev)
            resolved_edges_raw;
          let emit_duplicates_for_set owner_prefix_opt member_dws =
            let groups = ref String_map.empty in
            List.iter
              (fun dw ->
                let part =
                  match owner_prefix_opt with
                  | None -> dw.resolved_name
                  | Some _ -> part_name_of_resolved_name dw.resolved_name
                in
                let key = Tree_helpers.ascii_lowercase part in
                let prev =
                  Option.value ~default:0 (String_map.find_opt key !groups)
                in
                groups := String_map.add key (prev + 1) !groups)
              member_dws;
            String_map.iter
              (fun folded count ->
                if count >= 2 then
                  let subj_str =
                    match owner_prefix_opt with
                    | None -> folded
                    | Some owner_name -> owner_name ^ "#" ^ folded
                  in
                  tree_findings_rev :=
                    {
                      class_slug = cls_duplicate;
                      subject = Tree_helpers.subject_of_string subj_str;
                      location = None;
                      message =
                        Tree_helpers.message_of_string
                          ("Duplicate item name " ^ subj_str ^ ".");
                    }
                    :: !tree_findings_rev)
              !groups
          in
          let shared_set_members =
            Array.fold_left
              (fun acc dw ->
                if
                  Option.is_none dw.design
                  && Option.is_none dw.specification
                  && Slug_form.is_slug dw.resolved_name
                then dw :: acc
                else acc)
              [] decl_arr
          in
          emit_duplicates_for_set None shared_set_members;
          for i = 0 to n_items - 1 do
            let owner = decl_arr.(i) in
            if owner.decl.kind = Kind_word.Design then
              let members =
                Array.fold_left
                  (fun acc dw ->
                    if
                      is_design_member_kind dw.decl.kind
                      && dw.design = Some owner.item_idx
                    then dw :: acc
                    else acc)
                  [] decl_arr
              in
              emit_duplicates_for_set (Some owner.resolved_name) members
            else if owner.is_top_level_spec then
              let members =
                Array.fold_left
                  (fun acc dw ->
                    if
                      is_part_kind dw.decl.kind
                      && dw.specification = Some owner.item_idx
                    then dw :: acc
                    else acc)
                  [] decl_arr
              in
              emit_duplicates_for_set (Some owner.resolved_name) members
          done;
          for i = 0 to n_items - 1 do
            let dw = decl_arr.(i) in
            let fi = dw.file_idx in
            let is_code =
              File_extraction.file_kind dw.file = File_extraction.Code
            in
            let is_md = not is_code in
            let cond1 = dw.decl.kind = Kind_word.Design && is_code in
            let cond2 =
              dw.decl.kind = Kind_word.Design
              && (List.exists
                    (fun (other, sc) ->
                      other.item_idx <> dw.item_idx
                      && Line_set.subset dw.decl_lines sc)
                    file_design_scopes.(fi)
                 || List.exists
                      (fun (_, sc) -> Line_set.subset dw.decl_lines sc)
                      file_spec_scopes.(fi))
            in
            let cond3 =
              is_design_member_kind dw.decl.kind
              &&
              match
                Line_set.innermost file_design_scopes.(fi) dw.decl_lines
              with
              | Some d -> dw.design <> Some d.item_idx
              | None -> false
            in
            let cond4 =
              is_part_kind dw.decl.kind
              &&
              match Line_set.innermost file_spec_scopes.(fi) dw.decl_lines with
              | Some s -> dw.specification <> Some s.item_idx
              | None -> false
            in
            let cond5 =
              dw.decl.kind = Kind_word.Spec
              && List.exists
                   (fun (other, sc) ->
                     other.item_idx <> dw.item_idx
                     && Line_set.subset dw.decl_lines sc)
                   file_spec_scopes.(fi)
            in
            let cond6 =
              is_part_kind dw.decl.kind && Option.is_none dw.design
              && Option.is_none dw.specification
            in
            let cond7 =
              dw.decl.kind = Kind_word.Spec
              && Option.is_none dw.design
              && Option.is_some dw.decl.part_name
            in
            let cond8 =
              is_part_kind dw.decl.kind
              && Option.is_some dw.decl.part_name
              && is_md
              &&
              let dw_path = File_extraction.path dw.file in
              match (dw.design, dw.specification) with
              | Some d_idx, None ->
                  not
                    (Path.equal dw_path
                       (File_extraction.path decl_arr.(d_idx - 1).file))
              | None, Some s_idx ->
                  not
                    (Path.equal dw_path
                       (File_extraction.path decl_arr.(s_idx - 1).file))
              | Some _, Some _ | None, None -> false
            in
            if
              cond1 || cond2 || cond3 || cond4 || cond5 || cond6 || cond7
              || cond8
            then
              let path = File_extraction.path dw.file in
              tree_findings_rev :=
                {
                  class_slug = cls_misplaced_decl;
                  subject = Tree_helpers.position_subject path dw.decl.span.at;
                  location =
                    Some (Tree_helpers.location_of_span path dw.decl.span);
                  message =
                    Tree_helpers.message_of_string
                      ("Declaration " ^ dw.resolved_name
                     ^ " is misplaced for its scope or file.");
                }
                :: !tree_findings_rev
          done;
          let extern_dirs_rev = ref [] in
          let owner_extern_pairs = Array.make n_items [] in
          for fi = 0 to n_files - 1 do
            let f = file_arr.(fi) in
            let path = File_extraction.path f in
            List.iter
              (fun (ext : File_extraction.extern_line) ->
                match standing_in fi (Line_set.of_list ext.file_lines) with
                | Some (Source_item owner_idx)
                  when decl_arr.(owner_idx - 1).decl.kind = Kind_word.Design
                       || decl_arr.(owner_idx - 1).is_top_level_spec ->
                    let owner = decl_arr.(owner_idx - 1) in
                    let owner_path = File_extraction.path owner.file in
                    let target_name =
                      owner.resolved_name ^ "#" ^ ext.part_name
                    in
                    let valid =
                      if owner.decl.kind = Kind_word.Design then
                        match ext.kind_word with
                        | Kind_word.Spec ->
                            Array.exists
                              (fun x ->
                                x.decl.kind = Kind_word.Spec
                                && x.design = Some owner.item_idx
                                && String.equal x.resolved_name target_name
                                && not
                                     (Path.equal
                                        (File_extraction.path x.file)
                                        owner_path))
                              decl_arr
                        | kw when is_part_kind kw ->
                            Array.exists
                              (fun x ->
                                x.decl.kind = kw
                                && x.design = Some owner.item_idx
                                && Option.is_none x.specification
                                && String.equal x.resolved_name target_name
                                && not
                                     (Path.equal
                                        (File_extraction.path x.file)
                                        owner_path))
                              decl_arr
                        | _ -> false
                      else if is_part_kind ext.kind_word then
                        Array.exists
                          (fun x ->
                            x.decl.kind = ext.kind_word
                            && x.specification = Some owner.item_idx
                            && String.equal x.resolved_name target_name
                            && not
                                 (Path.equal
                                    (File_extraction.path x.file)
                                    owner_path))
                          decl_arr
                      else false
                    in
                    owner_extern_pairs.(owner_idx - 1) <-
                      (ext.kind_word, ext.part_name)
                      :: owner_extern_pairs.(owner_idx - 1);
                    extern_dirs_rev :=
                      {
                        file = path;
                        at = ext.span.at;
                        owner = owner_idx;
                        kind_word = ext.kind_word;
                        part_name =
                          Tree_helpers.text_of_valid_utf8 ext.part_name;
                        valid;
                      }
                      :: !extern_dirs_rev;
                    if not valid then
                      tree_findings_rev :=
                        {
                          class_slug = cls_extern_mismatch;
                          subject =
                            Tree_helpers.position_subject path ext.span.at;
                          location =
                            Some (Tree_helpers.location_of_span path ext.span);
                          message =
                            Tree_helpers.message_of_string
                              ("Extern directive for " ^ target_name
                             ^ " matches no cross-file held item.");
                        }
                        :: !tree_findings_rev
                | _ ->
                    tree_findings_rev :=
                      {
                        class_slug = cls_misplaced_decl;
                        subject = Tree_helpers.position_subject path ext.span.at;
                        location =
                          Some (Tree_helpers.location_of_span path ext.span);
                        message =
                          Tree_helpers.message_of_string
                            "Extern directive stands outside any design or \
                             top-level specification.";
                      }
                      :: !tree_findings_rev)
              (File_extraction.externs f)
          done;
          for i = 0 to n_items - 1 do
            let x = decl_arr.(i) in
            let x_path = File_extraction.path x.file in
            let x_part = part_name_of_resolved_name x.resolved_name in
            let check_owner owner_idx =
              let owner = decl_arr.(owner_idx - 1) in
              let owner_path = File_extraction.path owner.file in
              if not (Path.equal x_path owner_path) then
                let has_matching_extern =
                  List.exists
                    (fun (kw, pn) -> kw = x.decl.kind && String.equal pn x_part)
                    owner_extern_pairs.(owner_idx - 1)
                in
                if not has_matching_extern then
                  tree_findings_rev :=
                    {
                      class_slug = cls_extern_mismatch;
                      subject =
                        Tree_helpers.position_subject x_path x.decl.span.at;
                      location =
                        Some (Tree_helpers.location_of_span x_path x.decl.span);
                      message =
                        Tree_helpers.message_of_string
                          ("Cross-file held item " ^ x.resolved_name
                         ^ " lacks a matching @extern directive.");
                    }
                    :: !tree_findings_rev
            in
            (match x.design with
            | Some d_idx
              when x.decl.kind = Kind_word.Spec
                   || is_part_kind x.decl.kind
                      && Option.is_none x.specification ->
                check_owner d_idx
            | _ -> ());
            match x.specification with
            | Some s_idx when decl_arr.(s_idx - 1).is_top_level_spec ->
                check_owner s_idx
            | _ -> ()
          done;
          let extern_directives =
            List.sort
              (fun (a : extern_directive) (b : extern_directive) ->
                let c = Path.compare a.file b.file in
                if c <> 0 then c else Tree_helpers.compare_position a.at b.at)
              !extern_dirs_rev
          in
          let acks =
            let acc = ref [] in
            for fi = 0 to n_files - 1 do
              let f = file_arr.(fi) in
              let path = File_extraction.path f in
              List.iter
                (fun (a : File_extraction.ack_line) ->
                  acc :=
                    {
                      file = path;
                      at = a.span.at;
                      after = a.span.after;
                      span = a.span.slice;
                      finding_class = a.finding_class;
                      subject = a.subject;
                      hash_prefix = a.hash_prefix;
                    }
                    :: !acc)
                (File_extraction.acks f)
            done;
            List.sort
              (fun (a : ack) (b : ack) ->
                let c = Path.compare a.file b.file in
                if c <> 0 then c else Tree_helpers.compare_position a.at b.at)
              !acc
          in
          let tree_findings =
            List.sort compare_raw_finding !tree_findings_rev
          in
          Ok
            {
              read_files;
              items;
              examples;
              tests;
              sites;
              edges;
              status_tags;
              extern_directives;
              acks;
              file_findings;
              tree_findings;
            })

let read_files t = t.read_files
let items t = t.items
let examples t = t.examples
let tests t = t.tests
let sites t = t.sites
let edges t = t.edges
let status_tags t = t.status_tags
let extern_directives t = t.extern_directives
let acks t = t.acks

let materialize ~tree raw =
  match
    Sinter_findings.Finding_parts.make ~tree:(Some tree)
      ~class_slug:raw.class_slug ~subject:raw.subject ~message:raw.message
      ~location:raw.location ~mark:None ~related:[] ~ackable:false
  with
  | Ok f -> f
  | Error _ -> invalid_arg "failed to materialize finding"

let file_findings ~tree t = List.map (materialize ~tree) t.file_findings
let tree_findings ~tree t = List.map (materialize ~tree) t.tree_findings

let findings ~tree t =
  let merged =
    List.sort compare_raw_finding (t.file_findings @ t.tree_findings)
  in
  List.map (materialize ~tree) merged
