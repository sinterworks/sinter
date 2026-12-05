(* SPDX-License-Identifier: Apache-2.0 *)
(* Copyright 2026 The Sinter Authors *)

let is_char c =
  c = 0x9 || c = 0xA || c = 0xD
  || (c >= 0x20 && c <= 0xD7FF)
  || (c >= 0xE000 && c <= 0xFFFD)
  || (c >= 0x10000 && c <= 0x10FFFF)

let is_space c = c = 0x20 || c = 0x9 || c = 0xA

let is_name_start c =
  (c >= 0x61 && c <= 0x7A)
  || (c >= 0x41 && c <= 0x5A)
  || c = 0x3A || c = 0x5F
  || c >= 0xC0
     && (c <= 0xD6
        || (c >= 0xD8 && c <= 0xF6)
        || (c >= 0xF8 && c <= 0x2FF)
        || (c >= 0x370 && c <= 0x37D)
        || (c >= 0x37F && c <= 0x1FFF)
        || (c >= 0x200C && c <= 0x200D)
        || (c >= 0x2070 && c <= 0x218F)
        || (c >= 0x2C00 && c <= 0x2FEF)
        || c >= 0x3001
           && c
              <= (0xD7FF
                 [@mutaml.skip
                   "The text holds no code point from U+D800 to U+DFFF, so a \
                    bound of U+D800 gives the same result for every character."])
        || (c >= 0xF900 && c <= 0xFDCF)
        || c >= 0xFDF0
           && c
              <= (0xFFFD
                 [@mutaml.skip
                   "U+FFFE does not match the production Char, so the text \
                    never holds it, and a bound of U+FFFE gives the same \
                    result for every character."])
        || (c >= 0x10000 && c <= 0xEFFFF))

let is_name_char c =
  is_name_start c
  || c >= 0x30
     && c
        <= (0x39
           [@mutaml.skip
             "U+003A is a NameStartChar, so a bound of U+003A gives the same \
              result for every code point."])
  || c = 0x2D || c = 0x2E || c = 0xB7
  || c >= 0x300
     && c
        <= (0x36F
           [@mutaml.skip
             "U+0370 is a NameStartChar, so a bound of U+0370 gives the same \
              result for every code point."])
  || (c >= 0x203F && c <= 0x2040)
