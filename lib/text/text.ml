(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

type t = string
type slice = { from : int; to_ : int }
type decode_error = Invalid_utf_8 of { place : int }

let is_continuation byte = Char.code byte land 0xC0 = 0x80

(* @satisfies text#decode-utf-8@r1
   Validates each byte sequence against RFC 3629 UTF-8 in one linear pass.
   Returns a valid sequence without copying while keeping a leading U+FEFF,
   every carriage return, and every character without normalization. Returns
   the 1-based byte index of the first invalid byte with no text when the
   sequence is invalid. *)
let decode bytes =
  let n = String.length bytes in
  let rec scan i =
    if i = n then Ok bytes
    else
      let d = String.get_utf_8_uchar bytes i in
      if Uchar.utf_decode_is_valid d then scan (i + Uchar.utf_decode_length d)
      else Error (Invalid_utf_8 { place = i + 1 })
  in
  scan 0

(* @satisfies text#encode-utf-8@r1
   Stores every value of Text.t directly as its RFC 3629 UTF-8 encoding and
   returns that exact byte sequence in constant time. *)
let encode text = text
let empty = ""
let byte_length text = String.length text

let length text =
  let n = String.length text in
  let rec go i count =
    if i = n then count
    else
      let count = if is_continuation text.[i] then count else count + 1 in
      go (i + 1) count
  in
  go 0 0

let is_ascii text = String.for_all (fun c -> Char.code c land 0x80 = 0) text
let has_byte_order_mark text = String.starts_with ~prefix:"\xef\xbb\xbf" text

let body text =
  { from = (if has_byte_order_mark text then 1 else 0); to_ = length text }

let byte_at_boundary text target start_byte start_char =
  let n = String.length text in
  let rec go i c =
    if c = target then Some i
    else if i = n then None
    else
      let step = Uchar.utf_decode_length (String.get_utf_8_uchar text i) in
      go (i + step) (c + 1)
  in
  go start_byte start_char

let sub text { from; to_ } =
  if
    (from < 0 || to_ < from)
    [@mutaml.skip
      "byte_at_boundary returns None when from is negative or to_ is less than \
       from; this guard keeps time linear in to_ without changing any result"]
  then None
  else
    match byte_at_boundary text from 0 0 with
    | None -> None
    | Some start -> (
        match byte_at_boundary text to_ start from with
        | None -> None
        | Some stop -> Some (String.sub text start (stop - start)))

let concat texts = String.concat "" texts
let equal = String.equal
let compare = String.compare

module Indexed = struct
  type index =
    | Ascii
    | Utf8 of { length : int; base_chars : int array; lead_mask : bytes }

  type t = { text : string; has_nul : bool; index : index }

  let popcount32 x =
    let x = x - ((x lsr 1) land 0x5555_5555) in
    let x = (x land 0x3333_3333) + ((x lsr 2) land 0x3333_3333) in
    let x = (x + (x lsr 4)) land 0x0F0F_0F0F in
    ((x * 0x0101_0101) lsr 24) land 0xFF

  let select_bit32 mask target =
    let rec go half m rem bit =
      if half = 0 then bit
      else
        let count = popcount32 (m land ((1 lsl half) - 1)) in
        let next = half lsr 1 in
        if rem < count then go next m rem bit
        else go next (m lsr half) (rem - count) (bit + half)
    in
    go 16 mask target 0

  let select_bit ~low ~high target =
    let low_count = popcount32 low in
    if target < low_count then select_bit32 low target
    else 32 + select_bit32 high (target - low_count)

  let build_utf8 text n =
    let blocks =
      (n
     + (63
       [@mutaml.skip
         "adding 64 instead of 63 appends one trailing block at base = length \
          when n is a multiple of 64, and byte_of_boundary never selects that \
          block because it searches only boundaries below length"]))
      lsr 6
    in
    let lead_mask = Bytes.create (blocks lsl 3) in
    let chars = ref 0 in
    let nul = ref false in
    let base_chars =
      Array.init blocks (fun blk ->
          let base = !chars in
          let block_start = blk lsl 6 in
          let block_end = min n (block_start + 64) in
          let low = ref 0 in
          let high = ref 0 in
          for i = block_start to block_end - 1 do
            let b = Char.code text.[i] in
            if b = 0 then nul := true;
            if b land 0xC0 <> 0x80 then (
              let bit = i land 63 in
              if bit < 32 then low := !low lor (1 lsl bit)
              else high := !high lor (1 lsl (bit land 31));
              incr chars)
          done;
          let off = blk lsl 3 in
          Bytes.set_int32_ne lead_mask off (Int32.of_int !low);
          Bytes.set_int32_ne lead_mask (off + 4) (Int32.of_int !high);
          base)
    in
    {
      text;
      has_nul = !nul;
      index = Utf8 { length = !chars; base_chars; lead_mask };
    }

  let of_text text =
    let n = String.length text in
    let rec scan_ascii i has_nul =
      if i = n then { text; has_nul; index = Ascii }
      else
        let b = Char.code text.[i] in
        if b land 0x80 <> 0 then build_utf8 text n
        else scan_ascii (i + 1) (has_nul || b = 0)
    in
    scan_ascii 0 false

  let text indexed = indexed.text
  let byte_length indexed = String.length indexed.text

  let length indexed =
    match indexed.index with
    | Ascii -> String.length indexed.text
    | Utf8 { length; _ } -> length

  let is_ascii indexed =
    match indexed.index with Ascii -> true | Utf8 _ -> false

  let has_nul indexed = indexed.has_nul

  let body indexed =
    {
      from = (if has_byte_order_mark indexed.text then 1 else 0);
      to_ = length indexed;
    }

  let boundary_of_byte indexed byte =
    let n = String.length indexed.text in
    if byte < 0 || byte > n then None
    else
      match indexed.index with
      | Ascii -> Some byte
      | Utf8 { length; base_chars; lead_mask } ->
          if byte = n then Some length
          else if is_continuation indexed.text.[byte] then None
          else
            let blk = byte lsr 6 in
            let bit = byte land 63 in
            let off = blk lsl 3 in
            let low =
              Int32.to_int (Bytes.get_int32_ne lead_mask off) land 0xFFFF_FFFF
            in
            let count =
              if bit land 32 = 0 then popcount32 (low land ((1 lsl bit) - 1))
              else
                let high =
                  Int32.to_int (Bytes.get_int32_ne lead_mask (off + 4))
                  land 0xFFFF_FFFF
                in
                popcount32 low
                + popcount32 (high land ((1 lsl (bit land 31)) - 1))
            in
            Some (base_chars.(blk) + count)

  let rec search_block base_chars boundary low high =
    if low = high then low
    else
      let mid = (low + high + 1) lsr 1 in
      if base_chars.(mid) <= boundary then
        search_block base_chars boundary mid high
      else search_block base_chars boundary low (mid - 1)

  let byte_of_boundary indexed boundary =
    let n = String.length indexed.text in
    match indexed.index with
    | Ascii -> if boundary < 0 || boundary > n then None else Some boundary
    | Utf8 { length; base_chars; lead_mask } ->
        if boundary < 0 || boundary > length then None
        else if boundary = length then Some n
        else
          let blk =
            search_block base_chars boundary 0 (Array.length base_chars - 1)
          in
          let off = blk lsl 3 in
          let low =
            Int32.to_int (Bytes.get_int32_ne lead_mask off) land 0xFFFF_FFFF
          in
          let high =
            Int32.to_int (Bytes.get_int32_ne lead_mask (off + 4))
            land 0xFFFF_FFFF
          in
          let bit = select_bit ~low ~high (boundary - base_chars.(blk)) in
          Some ((blk lsl 6) + bit)

  let sub indexed ({ from; to_ } : slice) =
    if to_ < from then None
    else
      match (byte_of_boundary indexed from, byte_of_boundary indexed to_) with
      | Some start, Some stop ->
          Some (String.sub indexed.text start (stop - start))
      | _ -> None
end
