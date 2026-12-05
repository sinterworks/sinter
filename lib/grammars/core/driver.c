/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include "tree_sitter/api.h"

#define EXPORT(name) __attribute__((visibility("default"), export_name(name)))
#define ERROR_SYMBOL ((TSSymbol)-1)
#define MAX_PATTERNS 65535u
#define MISSING_NODE 0xFFFFFFFFu

typedef struct {
  const void *id;
  uint32_t index;
} SinterNodeSlot;

typedef struct {
  const TSTree *tree;
  uint8_t *record;
  SinterNodeSlot *table;
  uint32_t mask;
  uint32_t count;
} SinterTreeIndex;

static void *checked_malloc(size_t bytes) {
  void *ptr = malloc(bytes);
  if (ptr == NULL) {
    abort();
  }
  return ptr;
}

static void *checked_calloc(size_t count, size_t size) {
  void *ptr = calloc(count, size);
  if (ptr == NULL) {
    abort();
  }
  return ptr;
}

static uint32_t hash_ptr(const void *p) {
  uint32_t x = (uint32_t)(uintptr_t)p;
  x ^= x >> 16;
  x *= 0x7feb352du;
  x ^= x >> 15;
  x *= 0x846ca68bu;
  x ^= x >> 16;
  return x;
}

static void put_u32(uint8_t *record, uint32_t *at, uint32_t word) {
  memcpy(record + *at, &word, sizeof word);
  *at += (uint32_t)sizeof word;
}

static void put_bytes(uint8_t *record, uint32_t *at, const void *data,
                      uint32_t length) {
  if (length > 0) {
    memcpy(record + *at, data, length);
    *at += length;
  }
}

static void table_insert(SinterNodeSlot *table, uint32_t mask, const void *id,
                         uint32_t index) {
  uint32_t slot = hash_ptr(id) & mask;
  while (table[slot].id != NULL) {
    slot = (slot + 1u) & mask;
  }
  table[slot].id = id;
  table[slot].index = index;
}

static uint32_t table_lookup(const SinterTreeIndex *idx, const void *id) {
  if (id == NULL) {
    return MISSING_NODE;
  }
  uint32_t slot = hash_ptr(id) & idx->mask;
  for (;;) {
    const void *entry = idx->table[slot].id;
    if (entry == NULL) {
      return MISSING_NODE;
    }
    if (entry == id) {
      return idx->table[slot].index;
    }
    slot = (slot + 1u) & idx->mask;
  }
}

static void push_word(uint32_t **buf, uint32_t *len, uint32_t *cap,
                      uint32_t word) {
  if (*len == *cap) {
    if (*cap > 0x1FFFFFFFu) {
      abort();
    }
    uint32_t next_cap = (*cap) * 2u;
    uint32_t *grown = realloc(*buf, (size_t)next_cap * sizeof(uint32_t));
    if (grown == NULL) {
      abort();
    }
    *buf = grown;
    *cap = next_cap;
  }
  (*buf)[*len] = word;
  (*len)++;
}

EXPORT("sinter_language_abi")
uint32_t sinter_language_abi(const TSLanguage *language) {
  return ts_language_abi_version(language);
}

EXPORT("sinter_parser")
TSParser *sinter_parser(const TSLanguage *language) {
  TSParser *parser = ts_parser_new();
  if (parser == NULL) {
    abort();
  }
  if (!ts_parser_set_language(parser, language)) {
    ts_parser_delete(parser);
    return NULL;
  }
  return parser;
}

EXPORT("sinter_symbols")
uint8_t *sinter_symbols(const TSLanguage *language) {
  uint32_t count = ts_language_symbol_count(language);
  uint64_t bytes = 8u + 4u * (uint64_t)count;
  for (uint32_t symbol = 0; symbol < count; symbol++) {
    bytes += strlen(ts_language_symbol_name(language, (TSSymbol)symbol));
  }
  if (bytes > 0xFFFFFFFFu) {
    abort();
  }
  uint8_t *record = checked_malloc((size_t)bytes);
  uint32_t at = 0;
  put_u32(record, &at, (uint32_t)bytes);
  put_u32(record, &at, count);
  for (uint32_t symbol = 0; symbol < count; symbol++) {
    put_u32(record, &at,
            (uint32_t)strlen(ts_language_symbol_name(language, (TSSymbol)symbol)));
  }
  for (uint32_t symbol = 0; symbol < count; symbol++) {
    const char *name = ts_language_symbol_name(language, (TSSymbol)symbol);
    uint32_t length = (uint32_t)strlen(name);
    put_bytes(record, &at, name, length);
  }
  return record;
}

EXPORT("sinter_word")
uint32_t sinter_word(const uint8_t *at) {
  uint32_t word;
  memcpy(&word, at, sizeof word);
  return word;
}

EXPORT("sinter_parse_tree")
TSTree *sinter_parse_tree(TSParser *parser, const char *text, uint32_t length) {
  return ts_parser_parse_string(parser, NULL, text, length);
}

EXPORT("sinter_tree_index")
SinterTreeIndex *sinter_tree_index(const TSLanguage *language,
                                   const TSTree *tree) {
  uint32_t error_symbol = ts_language_symbol_count(language);
  TSNode root = ts_tree_root_node(tree);
  uint32_t count = 0;
  TSTreeCursor cursor = ts_tree_cursor_new(root);
  for (;;) {
    if (count >= (0xFFFFFFFFu - 8u) / 16u) {
      abort();
    }
    count++;
    if (ts_tree_cursor_goto_first_child(&cursor)) {
      continue;
    }
    while (!ts_tree_cursor_goto_next_sibling(&cursor)) {
      if (!ts_tree_cursor_goto_parent(&cursor)) {
        goto counted;
      }
    }
  }
counted:
  if (count > 0x20000000u) {
    abort();
  }
  uint32_t cap = 4u;
  while (cap < count * 2u) {
    if (cap > 0x40000000u) {
      abort();
    }
    cap <<= 1u;
  }
  if ((uint64_t)cap * sizeof(SinterNodeSlot) > 0xFFFFFFFFu) {
    abort();
  }
  SinterTreeIndex *idx = checked_malloc(sizeof(SinterTreeIndex));
  uint8_t *record = checked_malloc(8u + 16u * (size_t)count);
  SinterNodeSlot *table = checked_calloc(cap, sizeof(SinterNodeSlot));
  uint32_t mask = cap - 1u;
  uint32_t at = 0;
  put_u32(record, &at, count);
  put_u32(record, &at, ts_node_has_error(root) ? 1u : 0u);
  ts_tree_cursor_reset(&cursor, root);
  uint32_t depth = 0;
  uint32_t node_index = 0;
  for (;;) {
    TSNode node = ts_tree_cursor_current_node(&cursor);
    TSSymbol symbol = ts_node_symbol(node);
    put_u32(record, &at, depth);
    put_u32(record, &at, symbol == ERROR_SYMBOL ? error_symbol : symbol);
    put_u32(record, &at, ts_node_start_byte(node));
    put_u32(record, &at, ts_node_end_byte(node));
    table_insert(table, mask, node.id, node_index);
    node_index++;
    if (ts_tree_cursor_goto_first_child(&cursor)) {
      depth++;
      continue;
    }
    while (!ts_tree_cursor_goto_next_sibling(&cursor)) {
      if (!ts_tree_cursor_goto_parent(&cursor)) {
        ts_tree_cursor_delete(&cursor);
        idx->tree = tree;
        idx->record = record;
        idx->table = table;
        idx->mask = mask;
        idx->count = count;
        return idx;
      }
      depth--;
    }
  }
}

EXPORT("sinter_tree_index_record")
uint8_t *sinter_tree_index_record(const SinterTreeIndex *idx) {
  return idx->record;
}

EXPORT("sinter_query_inspect")
uint8_t *sinter_query_inspect(const TSLanguage *language, const char *source,
                              uint32_t length) {
  uint32_t error_offset = 0;
  TSQueryError error_type = TSQueryErrorNone;
  TSQuery *query =
      ts_query_new(language, source, length, &error_offset, &error_type);
  if (query == NULL) {
    uint8_t *record = checked_malloc(16u);
    uint32_t at = 0;
    put_u32(record, &at, 16u);
    put_u32(record, &at, 0u);
    put_u32(record, &at, (uint32_t)error_type);
    put_u32(record, &at, error_offset);
    return record;
  }
  uint32_t pattern_count = ts_query_pattern_count(query);
  if (pattern_count > MAX_PATTERNS) {
    ts_query_delete(query);
    uint8_t *record = checked_malloc(8u);
    uint32_t at = 0;
    put_u32(record, &at, 8u);
    put_u32(record, &at, 2u);
    return record;
  }
  uint32_t capture_count = ts_query_capture_count(query);
  uint32_t string_count = ts_query_string_count(query);
  uint64_t bytes = 20u;
  for (uint32_t c = 0; c < capture_count; c++) {
    uint32_t name_len = 0;
    (void)ts_query_capture_name_for_id(query, c, &name_len);
    bytes += 4u + (uint64_t)name_len;
  }
  for (uint32_t s = 0; s < string_count; s++) {
    uint32_t str_len = 0;
    (void)ts_query_string_value_for_id(query, s, &str_len);
    bytes += 4u + (uint64_t)str_len;
  }
  bytes += (uint64_t)pattern_count * (uint64_t)capture_count;
  for (uint32_t p = 0; p < pattern_count; p++) {
    uint32_t step_count = 0;
    (void)ts_query_predicates_for_pattern(query, p, &step_count);
    bytes += 4u + 8u * (uint64_t)step_count;
  }
  if (bytes > 0xFFFFFFFFu) {
    ts_query_delete(query);
    abort();
  }
  uint8_t *record = checked_malloc((size_t)bytes);
  uint32_t at = 0;
  put_u32(record, &at, (uint32_t)bytes);
  put_u32(record, &at, 1u);
  put_u32(record, &at, pattern_count);
  put_u32(record, &at, capture_count);
  put_u32(record, &at, string_count);
  for (uint32_t c = 0; c < capture_count; c++) {
    uint32_t name_len = 0;
    const char *name = ts_query_capture_name_for_id(query, c, &name_len);
    put_u32(record, &at, name_len);
    put_bytes(record, &at, name, name_len);
  }
  for (uint32_t s = 0; s < string_count; s++) {
    uint32_t str_len = 0;
    const char *str = ts_query_string_value_for_id(query, s, &str_len);
    put_u32(record, &at, str_len);
    put_bytes(record, &at, str, str_len);
  }
  for (uint32_t p = 0; p < pattern_count; p++) {
    for (uint32_t c = 0; c < capture_count; c++) {
      TSQuantifier q = ts_query_capture_quantifier_for_id(query, p, c);
      record[at] = (uint8_t)q;
      at++;
    }
  }
  for (uint32_t p = 0; p < pattern_count; p++) {
    uint32_t step_count = 0;
    const TSQueryPredicateStep *steps =
        ts_query_predicates_for_pattern(query, p, &step_count);
    put_u32(record, &at, step_count);
    for (uint32_t i = 0; i < step_count; i++) {
      put_u32(record, &at, (uint32_t)steps[i].type);
      put_u32(record, &at, steps[i].value_id);
    }
  }
  ts_query_delete(query);
  return record;
}

EXPORT("sinter_query_exec")
uint8_t *sinter_query_exec(const TSLanguage *language,
                           const SinterTreeIndex *idx, const char *source,
                           uint32_t length) {
  uint32_t error_offset = 0;
  TSQueryError error_type = TSQueryErrorNone;
  TSQuery *query =
      ts_query_new(language, source, length, &error_offset, &error_type);
  if (query == NULL) {
    uint8_t *record = checked_malloc(8u);
    uint32_t at = 0;
    put_u32(record, &at, 8u);
    put_u32(record, &at, 0u);
    return record;
  }
  TSQueryCursor *cursor = ts_query_cursor_new();
  if (cursor == NULL) {
    ts_query_delete(query);
    abort();
  }
  ts_query_cursor_exec(cursor, query, ts_tree_root_node(idx->tree));
  uint32_t cap = 64u;
  uint32_t len = 3u;
  uint32_t *words = checked_malloc((size_t)cap * sizeof(uint32_t));
  uint32_t match_count = 0;
  TSQueryMatch match;
  while (ts_query_cursor_next_match(cursor, &match)) {
    if (match_count == 0xFFFFFFFFu) {
      free(words);
      ts_query_cursor_delete(cursor);
      ts_query_delete(query);
      abort();
    }
    match_count++;
    push_word(&words, &len, &cap, (uint32_t)match.pattern_index);
    push_word(&words, &len, &cap, (uint32_t)match.capture_count);
    for (uint32_t i = 0; i < (uint32_t)match.capture_count; i++) {
      uint32_t node_index = table_lookup(idx, match.captures[i].node.id);
      push_word(&words, &len, &cap, match.captures[i].index);
      push_word(&words, &len, &cap, node_index);
    }
  }
  bool exceeded = ts_query_cursor_did_exceed_match_limit(cursor);
  ts_query_cursor_delete(cursor);
  ts_query_delete(query);
  if (exceeded) {
    free(words);
    uint8_t *record = checked_malloc(8u);
    uint32_t at = 0;
    put_u32(record, &at, 8u);
    put_u32(record, &at, 2u);
    return record;
  }
  if ((uint64_t)len * 4u > 0xFFFFFFFFu) {
    free(words);
    abort();
  }
  words[0] = len * 4u;
  words[1] = 1u;
  words[2] = match_count;
  return (uint8_t *)words;
}
