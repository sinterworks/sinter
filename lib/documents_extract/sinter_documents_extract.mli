(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

(** Stage 1 single-file document extraction for [documents@r1].

    Keeps [cmarkit], [sinter.markdown_limits], [sinter.inline_citations],
    [sinter.pack_descriptor], [sinter.grammars], and [sinter.packs] isolated
    behind compact extraction records and narrow normalization helpers. *)

(** Valid bindings of the parameter [file-readers] and read-file selection. *)
module File_readers : sig
  (** A reader paired with a path set in a [file-readers] binding. *)
  type 'pack reader =
    | Markdown  (** the [markdown] reader *)
    | Pack of 'pack  (** a language pack reader *)

  type 'pack t
  (** A valid binding of [file-readers]. Every path set in the binding is valid.
  *)

  (** Why {!make} rejects a binding. Names the lowest 1-based pair index that
      fails. *)
  type error =
    | Invalid_glob of { pair : int; error : Sinter_paths.Path_set.glob_error }
        (** a glob text of this pair's path set is not a valid glob *)
    | Invalid_path_set of { pair : int; fault : Sinter_paths.Path_set.fault }
        (** this pair's path set fails path-set validation *)

  val make :
    ('pack reader * Sinter_text.Text.t list) list -> ('pack t, error) result
  (** [make pairs] validates each path set in order and returns [Ok binding], or
      [Error] for the lowest 1-based pair index whose path set is not valid. *)

  val pairs : 'pack t -> ('pack reader * Sinter_paths.Path_set.valid) list
  (** [pairs binding] returns the validated pairs in binding order. *)

  val is_excluded_path : Sinter_paths.Path.t -> bool
  (** [is_excluded_path path] is [true] when [path] starts with [.sinter/] (two
      or more path segments with segment 1 equal to [".sinter"]), and [false]
      otherwise. *)

  val reader : 'pack t -> Sinter_paths.Path.t -> (int * 'pack reader) option
  (** [reader binding path] returns [Some (index, r)] for the first 1-based pair
      whose path set contains [path], or [None] when no pair matches. *)

  val read_file_reader :
    'pack t -> Sinter_paths.Path.t -> (int * 'pack reader) option
  (** [read_file_reader binding path] returns [None] when {!is_excluded_path}
      holds for [path], and {!reader}[ binding path] otherwise. *)
end

(** Code-file parse nodes, comment sigils, and pluggable code readers. *)
module Code_parse : sig
  type comment_node = {
    node_order : int;  (** parse-tree-order index of this comment node *)
    slice : Sinter_text.Text.slice;  (** character-boundary slice in body *)
    tagged : bool;  (** [true] when this comment node is tagged *)
  }
  (** A [packs#comment-node@r1] in [packs#parse-tree-order@r1]. *)

  type definition_node = {
    node_order : int;  (** parse-tree-order index of this definition node *)
    slice : Sinter_text.Text.slice;  (** character-boundary slice in body *)
  }
  (** A [packs#definition-node@r1] in [packs#parse-tree-order@r1]. *)

  type decoration_node = {
    node_order : int;  (** parse-tree-order index of this decoration node *)
    slice : Sinter_text.Text.slice;  (** character-boundary slice in body *)
  }
  (** A [packs#decoration-node@r1] in [packs#parse-tree-order@r1]. *)

  (** Whether a test node is a test case or a test suite ([packs#test-node@r1]).
  *)
  type test_kind = Test_case | Test_suite

  (** One piece of a test node's own name ([packs#test-name@r1]). *)
  type name_piece =
    | Text_piece of Sinter_text.Text.t  (** literal text from the source file *)
    | Placeholder of Sinter_text.Text.t  (** runner-interpolated placeholder *)

  type own_name = name_piece list
  (** The own-name pieces of one test node in parse-tree order. *)

  type name_path = own_name list
  (** The full name path of a test node: enclosing suite own names in parse-tree
      order followed by the test node's own name. *)

  val equal_name_piece : name_piece -> name_piece -> bool
  (** [equal_name_piece a b] is [true] when [a] and [b] have the same piece kind
      and equal texts, and [false] otherwise. *)

  val equal_name_path : name_path -> name_path -> bool
  (** [equal_name_path a b] is [true] when [a] and [b] are equal under
      [packs#test-name@r1], and [false] otherwise. *)

  type test_node = {
    node_order : int;  (** parse-tree-order index of this test node *)
    slice : Sinter_text.Text.slice;  (** character-boundary slice in body *)
    kind : test_kind;  (** test case or test suite *)
    name_path : name_path;  (** full name path of the test node *)
  }
  (** A [packs#test-node@r1] in [packs#parse-tree-order@r1]. *)

  type nodes = {
    comments : comment_node list;  (** comment nodes of the parsed file *)
    definitions : definition_node list;
        (** definition nodes of the parsed file *)
    decorations : decoration_node list;
        (** decoration nodes of the parsed file *)
    tests : test_node list;  (** test nodes of the parsed file *)
  }
  (** All extracted parse nodes of one code file. {!of_grammar_nodes} returns
      each list in strictly increasing [node_order]; callers of {!make_reader}
      supply distinct [node_order] values reflecting parse-tree order and valid
      body slices, and extraction sorts each list by [node_order]. *)

  (** Parse outcome of one code file ([packs#parse-result@r1]). *)
  type outcome = No_grammar | Parse_failure | Parsed of nodes

  type comment_sigils = {
    line : string list;  (** line-comment openers in descriptor order *)
    block : (string * string) list;
        (** block-comment [(opener, closer)] pairs in descriptor order *)
    inner : string list;  (** block-comment inner sigils in descriptor order *)
  }
  (** Comment sigils of a pack descriptor ([packs#comment-sigil@r1]). *)

  val comment_sigils_of_descriptor :
    Sinter_pack_descriptor.Descriptor.t -> comment_sigils
  (** [comment_sigils_of_descriptor d] extracts the line sigils, block pairs,
      and inner sigils of [d] in descriptor order. *)

  val of_grammar_nodes : Sinter_grammars.File_parse.nodes -> nodes
  (** [of_grammar_nodes n] converts {!Sinter_grammars.File_parse.nodes} to
      {!nodes} in linear time. *)

  type code_reader
  (** A code-file reader pairing comment sigils, foreign tag words (each
      starting with [@]), and a per-file parser. *)

  val make_reader :
    sigils:comment_sigils ->
    foreign_tag_words:string list ->
    parse:(Sinter_paths.Path.t -> Sinter_text.Text.Indexed.t -> outcome) ->
    code_reader
  (** [make_reader ~sigils ~foreign_tag_words ~parse] creates a pure code reader
      for tests and vector runners. *)

  val of_pack :
    ?limits:Sinter_grammars.Limits.t ->
    ?pattern_depth:int ->
    ?pattern_steps:int ->
    ?pattern_memory:int ->
    Sinter_packs.Pack.t ->
    code_reader
  (** [of_pack ?limits ?pattern_depth ?pattern_steps ?pattern_memory pack] wraps
      a validated {!Sinter_packs.Pack.t} as a code reader. Fatal pack errors
      surface through {!File_extraction.error}. *)

  val sigils : code_reader -> comment_sigils
  (** [sigils reader] is the comment sigils of [reader]. *)

  val foreign_tag_words : code_reader -> string list
  (** [foreign_tag_words reader] is the foreign tag words of [reader], each
      starting with [@]. *)

  val parse :
    code_reader ->
    Sinter_paths.Path.t ->
    Sinter_text.Text.Indexed.t ->
    (outcome, Sinter_packs.Pack.error) result
  (** [parse reader path indexed] parses [indexed] at [path] with [reader]. *)
end

(** Tests extracted from a single readable code file. *)
module File_test : sig
  type t = {
    file : Sinter_paths.Path.t;  (** valid path of the code file *)
    index : int;
        (** 1-based index of this test in [file] in [packs#parse-tree-order@r1]
        *)
    kind : Code_parse.test_kind;  (** test case or test suite *)
    name : Code_parse.name_path;  (** name path of the test node *)
    code : Sinter_text.Text.slice;  (** code slice of the test node *)
    at : Sinter_text.Lines.position;
        (** 1-based start position of [code] in [file] *)
    after : Sinter_text.Lines.position;
        (** 1-based end position immediately after [code] in [file] *)
    enclosing_suites : int list;
        (** 1-based indices in [file] of enclosing [Test_suite] tests, in
            [packs#parse-tree-order@r1] *)
    comments : Sinter_text.Text.slice list;
        (** slices of attached comment sequences on this test, sorted by start
            boundary *)
    comment_file_lines : int list list;
        (** for each attached tagged comment sequence on this test, the sorted
            0-based file-line indices that its tag text joins *)
  }
  (** One [documents#file-test@r1] with its resolved positions and attached
      comment-sequence lines. *)
end

(** Narrow CommonMark 0.31.2 normalization helper for [sinter.documents]. *)
module Markdown_norm : sig
  (** A Markdown resource limit that stopped parsing or re-parsing. *)
  type limit =
    | Size  (** byte size limit exceeded *)
    | Brackets  (** bracket nesting depth limit exceeded *)
    | Containers  (** container nesting depth limit exceeded *)

  type file_doc
  (** Compact normalization state for one declaration-bearing file. Holds only
      the compact per-declaration blocks or declaration-bearing tag texts and
      link reference definitions needed by {!normalize_item} and
      {!normalize_example}. *)

  type citation_resolver =
    origin:Sinter_text.Text.slice option ->
    Sinter_identifiers.Target.t ->
    string
  (** Resolves an accepted inline citation to its canonical target content-ID
      string (such as ["pin:..."], ["name:..."], or ["ext:..."]). [origin] is
      [Some slice] when the link comes directly from a link input of the file,
      and [None] when it comes from re-parsed text. *)

  val normalize_item :
    file_doc ->
    declaration_index:int ->
    hashed_file_lines:int list ->
    resolve:citation_resolver ->
    (Sinter_text.Text.t, limit) result
  (** [normalize_item doc ~declaration_index ~hashed_file_lines ~resolve]
      computes [documents#normalized-line@r1] for the declared item at 0-based
      [declaration_index] over sorted 0-based [hashed_file_lines]. Checks
      {!Sinter_markdown_limits.Markdown_limits.check} before every internal
      CommonMark re-parse and returns [Error l] if a limit stops re-parsing.

      @raise Invalid_argument
        when [declaration_index] is out of range for [doc]. *)

  val normalize_example :
    file_doc ->
    declaration_index:int ->
    example_index:int ->
    resolve:citation_resolver ->
    (Sinter_text.Text.t, limit) result
  (** [normalize_example doc ~declaration_index ~example_index ~resolve]
      computes [documents#normalized-line@r1] for the 1-based [example_index]-th
      example block of the declared item at 0-based [declaration_index]. Checks
      {!Sinter_markdown_limits.Markdown_limits.check} before every internal
      CommonMark re-parse.

      @raise Invalid_argument
        when [declaration_index] or [example_index] is out of range for [doc].
  *)
end

(** Stage 1 single-file extraction. *)
module File_extraction : sig
  (** Fatal stop during single-file extraction. *)
  type error =
    | Markdown_limit of Markdown_norm.limit
        (** a Markdown size, bracket-depth, or container-depth limit was
            exceeded *)
    | Pack_error of Sinter_packs.Pack.error
        (** a language pack failed to validate or hit a grammar runtime limit *)

  (** Whether an extracted file was read as Markdown or as code. *)
  type file_kind = Markdown | Code

  type span = {
    slice : Sinter_text.Text.slice;
        (** character-boundary slice in file text *)
    at : Sinter_text.Lines.position;  (** 1-based start position in file text *)
    after : Sinter_text.Lines.position;
        (** 1-based position immediately after [slice] in file text *)
  }
  (** A file-text origin slice paired with its 1-based start and end positions.
  *)

  (** Single-file finding classes ([documents#give-file-findings@r1]). *)
  type file_finding_class = Parse_error | Typo_tag | Ignored_tag

  type file_finding = {
    class_ : file_finding_class;  (** single-file finding class *)
    subject : Sinter_findings.Subject.t;  (** finding subject *)
    location : Sinter_findings.Location.t;  (** finding location in this file *)
    message : Sinter_findings.Message.t;
        (** human-readable diagnostic message *)
  }
  (** One single-file finding ready to receive its tree slot name in Stage 2. *)

  type example_block = {
    index : int;  (** 1-based index on its parent declaration *)
    lines : int list;  (** sorted 0-based file-line indices *)
  }
  (** An extracted trailing [@example] block ([documents#example-block@r1]). *)

  type declaration = {
    index : int;  (** 0-based index among this file's declarations *)
    kind : Sinter_identifiers.Kind_word.t;  (** declared-item kind word *)
    slug : string;
        (** leading slug written on the declaration tag line (container slug
            when [part_name] is [Some], otherwise the item slug or short part
            slug) *)
    part_name : string option;
        (** explicit part segment after [#] when written as [<slug>#<part>], or
            [None] *)
    revision : string option;
        (** revision label written after [@], or [None] for an unpinned [@term]
        *)
    span : span;  (** origin span of the declaration tag line *)
    file_lines : int list;
        (** sorted 0-based file-line indices of the declaration tag line *)
    raw_extent : int list;  (** sorted 0-based file-line indices *)
    scope : int list option;
        (** [Some lines] (sorted 0-based file-line indices) for [design] and
            [spec] ([documents#declaration-scope@r1]); [None] for other kinds *)
    example_blocks : example_block list;
        (** trailing [@example] blocks belonging to this declaration in order *)
  }
  (** One accepted declaration outside every example block. *)

  type citation_entry = {
    target : Sinter_identifiers.Target.t;  (** parsed citation target *)
    span : span;  (** origin span of this citation entry *)
    file_lines : int list;
        (** sorted 0-based file-line indices touched by this entry *)
  }
  (** One citation entry of an accepted citation line outside every example
      block. *)

  type citation = {
    word : Sinter_identifiers.Tag_word.t;  (** citation tag word *)
    span : span;  (** origin span of the citation tag line *)
    file_lines : int list;
        (** sorted 0-based file-line indices of the citation tag line *)
    entries : citation_entry list;
        (** citation entries on this tag line in written order *)
  }
  (** One accepted citation tag line outside every example block. *)

  type inline_citation = {
    target : Sinter_identifiers.Target.t;  (** parsed inline citation target *)
    span : span;  (** origin span of the link input *)
    file_lines : int list;
        (** sorted 0-based file-line indices touched by the link input *)
  }
  (** One accepted inline citation link input (including inside example blocks).
  *)

  type status_tag = {
    word : Sinter_identifiers.Tag_word.t;  (** status tag word *)
    span : span;  (** origin span of the status tag line *)
    file_lines : int list;
        (** sorted 0-based file-line indices of the status tag line *)
  }
  (** One accepted status tag line outside every example block. *)

  type extern_line = {
    kind_word : Sinter_identifiers.Kind_word.t;
        (** declared-item kind word written in [@extern <kind>:<part>] *)
    part_name : string;  (** part name written after [:] *)
    span : span;  (** origin span of the [@extern] tag line *)
    file_lines : int list;
        (** sorted 0-based file-line indices of the [@extern] tag line *)
  }
  (** One accepted [@extern] directive line outside every example block. *)

  type ack_line = {
    finding_class : Sinter_findings.Class_slug.t;
        (** finding class slug named on the [@ack] line *)
    subject : Sinter_findings.Subject.t;
        (** finding subject named on the [@ack] line *)
    hash_prefix : Sinter_text.Text.t;
        (** 8 to 64 lowercase hexadecimal digits of the acknowledged finding *)
    span : span;  (** origin span of the [@ack] tag line *)
    file_lines : int list;
        (** sorted 0-based file-line indices of the [@ack] tag line *)
  }
  (** One accepted [@ack] directive line outside every example block. *)

  type invalid_input = { span : span  (** origin span of the invalid input *) }
  (** One invalid tag-line input (outside every example block) or invalid link
      input ([documents#invalid-target-finding@r1]). *)

  (** Compact per-file site inputs for Stage 2 ([documents#tree-site@r1]). *)
  type site_info =
    | No_sites  (** file has no site seed inputs *)
    | Markdown_sites of {
        first_markdown_line : int;
            (** 0-based markdown-line index of the first line after front matter
            *)
        heading_lines : int list;
            (** sorted 0-based markdown-line indices of section-opening headings
            *)
        text_line_of_file_line : int option array;
            (** optional 1-based [text#line] number for each 0-based markdown
                line ([None] for empty markdown lines) *)
        seeds : int list list;
            (** non-empty sorted 0-based markdown-line lists for each site seed
            *)
      }  (** site-building inputs of a Markdown file *)
    | Code_sites of {
        sequences : code_site_sequence list;
            (** non-test comment sequences carrying at least one site seed *)
      }  (** site-building inputs of a code file *)

  and code_site_sequence = {
    file_lines : int list;
        (** sorted 0-based file-line indices of this comment sequence *)
    text_lines : int list;
        (** sorted 1-based [text#line] numbers touched by this comment sequence
        *)
    seeds : int list list;
        (** non-empty sorted 0-based file-line lists for each site seed in this
            sequence *)
  }

  type t
  (** Immutable compact Stage 1 extraction of one read file. *)

  val extract_markdown :
    limits:Sinter_markdown_limits.Markdown_limits.t ->
    binding:Sinter_identifiers.Binding.t ->
    reader_index:int ->
    path:Sinter_paths.Path.t ->
    bytes:string ->
    (t, error) result
  (** [extract_markdown ~limits ~binding ~reader_index ~path ~bytes] extracts a
      Markdown read file. Non-UTF-8 [bytes] yields [Ok] with an unreadable
      extraction carrying one [Parse_error] finding. Checks [limits] before
      every [Cmarkit.Doc.of_string] call. *)

  val extract_code :
    limits:Sinter_markdown_limits.Markdown_limits.t ->
    binding:Sinter_identifiers.Binding.t ->
    reader_index:int ->
    reader:Code_parse.code_reader ->
    path:Sinter_paths.Path.t ->
    bytes:string ->
    (t, error) result
  (** [extract_code ~limits ~binding ~reader_index ~reader ~path ~bytes]
      extracts a code read file. Non-UTF-8 [bytes], [No_grammar], or
      [Parse_failure] yields [Ok] with an unreadable extraction carrying one
      [Parse_error] finding. Fatal pack errors return [Error (Pack_error _)].

      @raise Invalid_argument
        when a pure code reader returns a parse node slice outside the file
        body. *)

  val extract :
    limits:Sinter_markdown_limits.Markdown_limits.t ->
    binding:Sinter_identifiers.Binding.t ->
    readers:Code_parse.code_reader File_readers.t ->
    path:Sinter_paths.Path.t ->
    bytes:string ->
    (t option, error) result
  (** [extract ~limits ~binding ~readers ~path ~bytes] selects the reader for
      [path] via {!File_readers.read_file_reader}. Returns [Ok None] when [path]
      is excluded or matches no path set, and [Ok (Some extraction)] otherwise.

      @raise Invalid_argument
        when a matched pure code reader returns a parse node slice outside the
        file body. *)

  val path : t -> Sinter_paths.Path.t
  (** [path e] is the valid path of [e]. *)

  val reader_index : t -> int
  (** [reader_index e] is the 1-based [file-readers] pair index of [e]. *)

  val file_kind : t -> file_kind
  (** [file_kind e] is {!Markdown} or {!Code}. *)

  val is_readable : t -> bool
  (** [is_readable e] is [true] when [e] is a readable file and [false] when [e]
      is unreadable. *)

  val file_lines : t -> Sinter_text.Text.slice array
  (** [file_lines e] is the sorted file-line slices retained for Stage 2 (empty
      when [e] has neither declarations nor site seeds). *)

  val declarations : t -> declaration list
  (** [declarations e] is the accepted declarations outside every example block.
  *)

  val tests : t -> File_test.t list
  (** [tests e] is the extracted code tests in parse-tree order (empty for
      Markdown or unreadable files). *)

  val citations : t -> citation list
  (** [citations e] is the accepted citation tag lines outside every example
      block. *)

  val inline_citations : t -> inline_citation list
  (** [inline_citations e] is the accepted inline citations of [e], including
      inside example blocks. *)

  val status_tags : t -> status_tag list
  (** [status_tags e] is the accepted status tag lines outside every example
      block. *)

  val externs : t -> extern_line list
  (** [externs e] is the accepted [@extern] lines outside every example block.
  *)

  val acks : t -> ack_line list
  (** [acks e] is the accepted [@ack] lines outside every example block. *)

  val invalid_inputs : t -> invalid_input list
  (** [invalid_inputs e] is the invalid tag-line inputs outside every example
      block and invalid link inputs of [e]. *)

  val file_findings : t -> file_finding list
  (** [file_findings e] is the single-file findings ([Parse_error], [Typo_tag],
      [Ignored_tag]) of [e]. *)

  val site_info : t -> site_info
  (** [site_info e] is the compact site-building input of [e]. *)

  val norm_doc : t -> Markdown_norm.file_doc option
  (** [norm_doc e] is [Some doc] when [e] declares at least one item, and [None]
      otherwise. *)
end
