/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#include <caml/alloc.h>
#include <caml/custom.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>

#include "sinter_wasm_engine.h"

static const uint8_t empty_bytes[1] = {0};

#define Handle_val(v) (*((void **)Data_custom_val(v)))

static value take_text(sinter_wasm_bytes bytes) {
  value text = caml_alloc_initialized_string(bytes.len, (const char *)bytes.data);
  sinter_wasm_bytes_free(bytes);
  return text;
}

static void raise_misuse(sinter_wasm_bytes message) {
  CAMLparam0();
  CAMLlocal1(text);
  text = take_text(message);
  caml_invalid_argument_value(text);
  CAMLnoreturn;
}

static void raise_fault(sinter_wasm_bytes message) {
  CAMLparam0();
  CAMLlocal1(text);
  text = take_text(message);
  caml_failwith_value(text);
  CAMLnoreturn;
}

static void *live_handle(value v, const char *released) {
  void *handle = Handle_val(v);
  if (handle == NULL) {
    caml_invalid_argument(released);
  }
  return handle;
}

static value alloc_handle(struct custom_operations *operations, void *handle,
                          mlsize_t memory) {
  value block = caml_alloc_custom_mem(operations, sizeof(void *), memory);
  Handle_val(block) = handle;
  return block;
}

static int copy_bytes(value bytes, uint8_t **owned, const uint8_t **source,
                      size_t *length) {
  size_t len = caml_string_length(bytes);
  *length = len;
  if (len == 0) {
    *owned = NULL;
    *source = empty_bytes;
    return 1;
  }
  uint8_t *copy = malloc(len);
  if (copy == NULL) {
    *owned = NULL;
    *source = empty_bytes;
    return 0;
  }
  memcpy(copy, String_val(bytes), len);
  *owned = copy;
  *source = copy;
  return 1;
}

#define HANDLE_OPERATIONS(kind, free_function)                                 \
  static void finalize_##kind(value v) {                                       \
    void *handle = Handle_val(v);                                              \
    Handle_val(v) = NULL;                                                      \
    if (handle != NULL) {                                                      \
      free_function(handle);                                                   \
    }                                                                          \
  }                                                                            \
  static struct custom_operations kind##_operations = {                        \
      "sinter.wasm_engine." #kind, finalize_##kind,                            \
      custom_compare_default,      custom_hash_default,                        \
      custom_serialize_default,    custom_deserialize_default,                 \
      custom_compare_ext_default,  custom_fixed_length_default};

HANDLE_OPERATIONS(engine, sinter_wasm_engine_free)
HANDLE_OPERATIONS(module, sinter_wasm_module_free)

#define Engine_val(v)                                                          \
  ((sinter_wasm_engine *)live_handle(v, "Sinter_wasm_engine: no engine"))
#define Module_val(v)                                                          \
  ((sinter_wasm_module *)live_handle(v, "Sinter_wasm_engine: no module"))

static value result_ok(value contents) {
  CAMLparam1(contents);
  CAMLlocal1(result);
  result = caml_alloc_small(1, 0);
  Field(result, 0) = contents;
  CAMLreturn(result);
}

static value result_error(value contents) {
  CAMLparam1(contents);
  CAMLlocal1(result);
  result = caml_alloc_small(1, 1);
  Field(result, 0) = contents;
  CAMLreturn(result);
}

CAMLprim value sinter_wasm_engine_create_stub(value stack) {
  CAMLparam1(stack);
  CAMLlocal1(handle);
  handle = alloc_handle(&engine_operations, NULL, 1 << 20);
  sinter_wasm_bytes message = {NULL, 0};
  sinter_wasm_engine *engine =
      sinter_wasm_engine_new((uint64_t)Long_val(stack), &message);
  if (engine == NULL) {
    CAMLreturn(result_error(take_text(message)));
  }
  Handle_val(handle) = engine;
  CAMLreturn(result_ok(handle));
}

CAMLprim value sinter_wasm_module_compile_stub(value engine, value bytes) {
  CAMLparam2(engine, bytes);
  CAMLlocal1(handle);
  sinter_wasm_engine *engine_ptr = Engine_val(engine);
  size_t length = caml_string_length(bytes);
  handle = alloc_handle(&module_operations, NULL, length);
  uint8_t *copy = NULL;
  const uint8_t *source = empty_bytes;
  if (!copy_bytes(bytes, &copy, &source, &length)) {
    caml_raise_out_of_memory();
  }
  sinter_wasm_bytes message = {NULL, 0};
  caml_enter_blocking_section_no_pending();
  sinter_wasm_module *module =
      sinter_wasm_module_new(engine_ptr, source, length, &message);
  caml_leave_blocking_section();
  free(copy);
  if (module == NULL) {
    CAMLreturn(result_error(take_text(message)));
  }
  Handle_val(handle) = module;
  CAMLreturn(result_ok(handle));
}

CAMLprim value sinter_wasm_module_import_count_stub(value module) {
  CAMLparam1(module);
  CAMLreturn(Val_long(sinter_wasm_module_import_count(Module_val(module))));
}

static value value_types(const uint8_t *codes, size_t len) {
  CAMLparam0();
  CAMLlocal2(list, cell);
  list = Val_emptylist;
  for (size_t i = len; i > 0; i--) {
    cell = caml_alloc_small(2, 0);
    Field(cell, 0) = Val_int(codes[i - 1]);
    Field(cell, 1) = list;
    list = cell;
  }
  CAMLreturn(list);
}

CAMLprim value sinter_wasm_module_exports_stub(value module) {
  CAMLparam1(module);
  CAMLlocal5(list, cell, pair, name, extern_value);
  CAMLlocal2(params, results);
  sinter_wasm_module *pointer = Module_val(module);
  size_t count = sinter_wasm_module_export_count(pointer);
  list = Val_emptylist;
  for (size_t i = count; i > 0; i--) {
    const uint8_t *name_data = NULL;
    size_t name_len = 0;
    uint32_t kind = 0;
    const uint8_t *param_codes = NULL;
    size_t params_len = 0;
    const uint8_t *result_codes = NULL;
    size_t results_len = 0;
    sinter_wasm_module_export(pointer, i - 1, &name_data, &name_len, &kind,
                              &param_codes, &params_len, &result_codes,
                              &results_len);
    name = caml_alloc_initialized_string(name_len, (const char *)name_data);
    if (kind == 0) {
      params = value_types(param_codes, params_len);
      results = value_types(result_codes, results_len);
      extern_value = caml_alloc_small(2, 0);
      Field(extern_value, 0) = params;
      Field(extern_value, 1) = results;
    } else {
      extern_value = Val_int(kind - 1);
    }
    pair = caml_alloc_small(2, 0);
    Field(pair, 0) = name;
    Field(pair, 1) = extern_value;
    cell = caml_alloc_small(2, 0);
    Field(cell, 0) = pair;
    Field(cell, 1) = list;
    list = cell;
  }
  CAMLreturn(list);
}

static value failure_value(sinter_wasm_failure failure) {
  CAMLparam0();
  CAMLlocal2(result, text);
  switch (failure.code) {
  case SINTER_WASM_FAILURE_TRAP:
    text = take_text(failure.message);
    result = caml_alloc_small(1, 0);
    Field(result, 0) = text;
    break;
  case SINTER_WASM_FAILURE_STACK:
    sinter_wasm_bytes_free(failure.message);
    result = Val_int(0);
    break;
  case SINTER_WASM_FAILURE_FUEL:
  case SINTER_WASM_FAILURE_MEMORY:
  case SINTER_WASM_FAILURE_TABLE:
    sinter_wasm_bytes_free(failure.message);
    result = caml_alloc_small(1, 1);
    Field(result, 0) = Val_int(failure.code - SINTER_WASM_FAILURE_FUEL);
    break;
  default:
    text = take_text(failure.message);
    result = caml_alloc_small(1, 2);
    Field(result, 0) = text;
    break;
  }
  CAMLreturn(result);
}

#define BUSY 1
#define RELEASE 2

struct box {
  void *handle;
  void (*release)(void *);
  atomic_int state;
};

#define Box_val(v) (*((struct box **)Data_custom_val(v)))

static void finalize_box(value v) {
  struct box *box = Box_val(v);
  Box_val(v) = NULL;
  if (box != NULL) {
    if (box->handle != NULL) {
      box->release(box->handle);
    }
    box->handle = NULL;
    free(box);
  }
}

static struct custom_operations instance_operations = {
    "sinter.wasm_engine.instance", finalize_box,
    custom_compare_default,        custom_hash_default,
    custom_serialize_default,      custom_deserialize_default,
    custom_compare_ext_default,    custom_fixed_length_default};

static struct custom_operations store_operations = {
    "sinter.wasm_engine.store",  finalize_box,
    custom_compare_default,      custom_hash_default,
    custom_serialize_default,    custom_deserialize_default,
    custom_compare_ext_default,  custom_fixed_length_default};

static void release_instance(void *handle) {
  sinter_wasm_instance_free((sinter_wasm_instance *)handle);
}

static void release_store(void *handle) {
  sinter_wasm_store_free((sinter_wasm_store *)handle);
}

static value alloc_box(struct custom_operations *operations,
                       void (*release)(void *)) {
  CAMLparam0();
  CAMLlocal1(block);
  block = caml_alloc_custom_mem(operations, sizeof(struct box *), 1 << 20);
  Box_val(block) = NULL;
  struct box *box = malloc(sizeof(struct box));
  if (box == NULL) {
    caml_raise_out_of_memory();
  }
  box->handle = NULL;
  box->release = release;
  atomic_init(&box->state, 0);
  Box_val(block) = box;
  CAMLreturn(block);
}

static const value busy_failure = Val_int(1);

static int take(struct box *box) {
  int idle = 0;
  return atomic_compare_exchange_strong(&box->state, &idle, BUSY);
}

static void give_back(struct box *box) {
  int state = atomic_load(&box->state);
  for (;;) {
    if (state & RELEASE) {
      if (box->handle != NULL) {
        box->release(box->handle);
      }
      box->handle = NULL;
      atomic_store(&box->state, 0);
      return;
    }
    if (atomic_compare_exchange_weak(&box->state, &state, 0)) {
      return;
    }
  }
}

static void *live_box(struct box *box, const char *released) {
  if (box->handle == NULL) {
    give_back(box);
    caml_invalid_argument(released);
  }
  return box->handle;
}

#define live_instance(box)                                                     \
  ((sinter_wasm_instance *)live_box(                                           \
      box, "Sinter_wasm_engine.Instance: the instance was released"))

#define live_store(box)                                                        \
  ((sinter_wasm_store *)live_box(                                              \
      box, "Sinter_wasm_engine.Store: the store was released"))

static void raise_misuse_after(struct box *box, sinter_wasm_bytes message) {
  give_back(box);
  raise_misuse(message);
}

static void raise_fault_after(struct box *box, sinter_wasm_bytes message) {
  give_back(box);
  raise_fault(message);
}

static void check_after(struct box *box, int32_t code,
                        sinter_wasm_bytes message) {
  if (code == SINTER_WASM_MISUSE) {
    raise_misuse_after(box, message);
  }
  if (code != SINTER_WASM_DONE) {
    raise_fault_after(box, message);
  }
}

static void release_box(struct box *box) {
  for (;;) {
    if (take(box)) {
      if (box->handle != NULL) {
        box->release(box->handle);
      }
      box->handle = NULL;
      atomic_store(&box->state, 0);
      return;
    }
    int state = atomic_load(&box->state);
    if ((state & BUSY) &&
        atomic_compare_exchange_weak(&box->state, &state, state | RELEASE)) {
      return;
    }
  }
}

static sinter_wasm_value *values_of(value arguments, mlsize_t count) {
  sinter_wasm_value *given = NULL;
  if (count > 0) {
    given = malloc(count * sizeof(sinter_wasm_value));
    if (given == NULL) {
      return NULL;
    }
  }
  for (mlsize_t i = 0; i < count; i++) {
    value argument = Field(arguments, i);
    if (Tag_val(argument) == 0) {
      given[i].kind = 0;
      given[i].bits = (uint64_t)(uint32_t)Int32_val(Field(argument, 0));
    } else {
      given[i].kind = 1;
      given[i].bits = (uint64_t)Int64_val(Field(argument, 0));
    }
  }
  return given;
}

static value result_of(uint32_t kind, sinter_wasm_value number) {
  if (kind == 1) {
    return caml_copy_int32((int32_t)(uint32_t)number.bits);
  }
  if (kind == 2) {
    return caml_copy_int64((int64_t)number.bits);
  }
  return Val_unit;
}

CAMLprim value sinter_wasm_instance_create_stub(value module, value fuel,
                                                value memory, value table) {
  CAMLparam4(module, fuel, memory, table);
  CAMLlocal1(handle);
  sinter_wasm_module *module_ptr = Module_val(module);
  handle = alloc_box(&instance_operations, release_instance);
  sinter_wasm_limits limits;
  limits.fuel = (uint64_t)Long_val(fuel);
  limits.memory = (uint64_t)Long_val(memory);
  limits.table = (uint64_t)Long_val(table);
  int32_t code = SINTER_WASM_DONE;
  sinter_wasm_failure failure = {SINTER_WASM_FAILURE_FAULT, {NULL, 0}};
  caml_enter_blocking_section_no_pending();
  sinter_wasm_instance *instance =
      sinter_wasm_instance_new(module_ptr, limits, &code, &failure);
  caml_leave_blocking_section();
  if (instance != NULL) {
    Box_val(handle)->handle = instance;
    CAMLreturn(result_ok(handle));
  }
  if (code == SINTER_WASM_MISUSE) {
    raise_misuse(failure.message);
  }
  CAMLreturn(result_error(failure_value(failure)));
}

CAMLprim value sinter_wasm_instance_release_stub(value instance) {
  CAMLparam1(instance);
  release_box(Box_val(instance));
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_wasm_instance_invoke_stub(value instance, value name,
                                                value arguments,
                                                value result_type) {
  CAMLparam4(instance, name, arguments, result_type);
  CAMLlocal1(result);
  struct box *box = Box_val(instance);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  sinter_wasm_instance *pointer = live_instance(box);
  mlsize_t count = Wosize_val(arguments);
  sinter_wasm_value *given = values_of(arguments, count);
  if (count > 0 && given == NULL) {
    give_back(box);
    caml_raise_out_of_memory();
  }
  size_t name_len = 0;
  uint8_t *name_copy = NULL;
  const uint8_t *name_src = empty_bytes;
  if (!copy_bytes(name, &name_copy, &name_src, &name_len)) {
    free(given);
    give_back(box);
    caml_raise_out_of_memory();
  }
  uint32_t kind = (uint32_t)Int_val(result_type);
  sinter_wasm_value number = {0, 0};
  sinter_wasm_failure failure = {SINTER_WASM_FAILURE_FAULT, {NULL, 0}};
  caml_enter_blocking_section_no_pending();
  int32_t code = sinter_wasm_instance_invoke(
      pointer, name_src, name_len, given, count, kind, &number, &failure);
  caml_leave_blocking_section();
  free(name_copy);
  free(given);
  if (code == SINTER_WASM_MISUSE) {
    raise_misuse_after(box, failure.message);
  }
  give_back(box);
  if (code == SINTER_WASM_DONE) {
    result = result_of(kind, number);
    CAMLreturn(result_ok(result));
  }
  CAMLreturn(result_error(failure_value(failure)));
}

CAMLprim value sinter_wasm_instance_memory_size_stub(value instance,
                                                     value name) {
  CAMLparam2(instance, name);
  struct box *box = Box_val(instance);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  uint64_t size = 0;
  sinter_wasm_bytes message = {NULL, 0};
  int32_t code = sinter_wasm_instance_memory_size(
      live_instance(box), (const uint8_t *)String_val(name),
      caml_string_length(name), &size, &message);
  check_after(box, code, message);
  give_back(box);
  CAMLreturn(result_ok(Val_long(size)));
}

CAMLprim value sinter_wasm_instance_read_stub(value instance, value name,
                                              value address, value length) {
  CAMLparam4(instance, name, address, length);
  CAMLlocal1(bytes);
  sinter_wasm_bytes message = {NULL, 0};
  if (!take(Box_val(instance))) {
    CAMLreturn(result_error(busy_failure));
  }
  int32_t code = sinter_wasm_instance_read(
      live_instance(Box_val(instance)), (const uint8_t *)String_val(name),
      caml_string_length(name), (uint64_t)Long_val(address),
      (uint64_t)Long_val(length), NULL, &message);
  check_after(Box_val(instance), code, message);
  give_back(Box_val(instance));
  bytes = caml_alloc_string((mlsize_t)Long_val(length));
  if (!take(Box_val(instance))) {
    CAMLreturn(result_error(busy_failure));
  }
  code = sinter_wasm_instance_read(
      live_instance(Box_val(instance)), (const uint8_t *)String_val(name),
      caml_string_length(name), (uint64_t)Long_val(address),
      (uint64_t)Long_val(length), (uint8_t *)Bytes_val(bytes), &message);
  check_after(Box_val(instance), code, message);
  give_back(Box_val(instance));
  CAMLreturn(result_ok(bytes));
}

CAMLprim value sinter_wasm_instance_write_stub(value instance, value name,
                                               value address, value bytes) {
  CAMLparam4(instance, name, address, bytes);
  struct box *box = Box_val(instance);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  sinter_wasm_bytes message = {NULL, 0};
  int32_t code = sinter_wasm_instance_write(
      live_instance(box), (const uint8_t *)String_val(name),
      caml_string_length(name), (uint64_t)Long_val(address),
      (const uint8_t *)String_val(bytes), caml_string_length(bytes), &message);
  check_after(box, code, message);
  give_back(box);
  CAMLreturn(result_ok(Val_unit));
}

static value option_some(value contents) {
  CAMLparam1(contents);
  CAMLlocal1(option);
  option = caml_alloc_small(1, 0);
  Field(option, 0) = contents;
  CAMLreturn(option);
}

CAMLprim value sinter_wasm_module_imports_stub(value module) {
  CAMLparam1(module);
  CAMLlocal5(list, cell, record, module_name, name);
  CAMLlocal4(type_value, params, results, maximum);
  sinter_wasm_module *pointer = Module_val(module);
  size_t count = sinter_wasm_module_import_count(pointer);
  list = Val_emptylist;
  for (size_t i = count; i > 0; i--) {
    const uint8_t *module_data = NULL;
    size_t module_len = 0;
    const uint8_t *name_data = NULL;
    size_t name_len = 0;
    uint32_t kind = 0;
    const uint8_t *param_codes = NULL;
    size_t params_len = 0;
    const uint8_t *result_codes = NULL;
    size_t results_len = 0;
    uint64_t minimum = 0;
    uint64_t maximum_value = 0;
    int32_t has_maximum = 0;
    uint8_t global_type = 0;
    int32_t mutable_ = 0;
    sinter_wasm_module_import(pointer, i - 1, &module_data, &module_len,
                              &name_data, &name_len, &kind, &param_codes,
                              &params_len, &result_codes, &results_len,
                              &minimum, &maximum_value, &has_maximum,
                              &global_type, &mutable_);
    module_name =
        caml_alloc_initialized_string(module_len, (const char *)module_data);
    name = caml_alloc_initialized_string(name_len, (const char *)name_data);
    switch (kind) {
    case 0:
      params = value_types(param_codes, params_len);
      results = value_types(result_codes, results_len);
      type_value = caml_alloc_small(2, 0);
      Field(type_value, 0) = params;
      Field(type_value, 1) = results;
      break;
    case 1:
      maximum = Val_none;
      if (has_maximum) {
        maximum = option_some(Val_long(maximum_value));
      }
      type_value = caml_alloc_small(2, 1);
      Field(type_value, 0) = Val_long(minimum);
      Field(type_value, 1) = maximum;
      break;
    case 2:
      maximum = Val_none;
      if (has_maximum) {
        maximum = option_some(Val_long(maximum_value));
      }
      type_value = caml_alloc_small(3, 2);
      Field(type_value, 0) = Val_int(global_type);
      Field(type_value, 1) = Val_long(minimum);
      Field(type_value, 2) = maximum;
      break;
    default:
      type_value = caml_alloc_small(2, 3);
      Field(type_value, 0) = Val_int(global_type);
      Field(type_value, 1) = Val_bool(mutable_);
      break;
    }
    record = caml_alloc_small(3, 0);
    Field(record, 0) = module_name;
    Field(record, 1) = name;
    Field(record, 2) = type_value;
    cell = caml_alloc_small(2, 0);
    Field(cell, 0) = record;
    Field(cell, 1) = list;
    list = cell;
  }
  CAMLreturn(list);
}

CAMLprim value sinter_wasm_store_create_stub(value engine, value fuel,
                                             value memory, value table) {
  CAMLparam4(engine, fuel, memory, table);
  CAMLlocal1(handle);
  sinter_wasm_engine *engine_ptr = Engine_val(engine);
  handle = alloc_box(&store_operations, release_store);
  sinter_wasm_limits limits;
  limits.fuel = (uint64_t)Long_val(fuel);
  limits.memory = (uint64_t)Long_val(memory);
  limits.table = (uint64_t)Long_val(table);
  sinter_wasm_bytes message = {NULL, 0};
  sinter_wasm_store *store = sinter_wasm_store_new(engine_ptr, limits, &message);
  if (store == NULL) {
    raise_fault(message);
  }
  Box_val(handle)->handle = store;
  CAMLreturn(handle);
}

CAMLprim value sinter_wasm_store_release_stub(value store) {
  CAMLparam1(store);
  release_box(Box_val(store));
  CAMLreturn(Val_unit);
}

static value failed_after(struct box *box, int32_t code,
                          sinter_wasm_failure failure) {
  if (code == SINTER_WASM_MISUSE) {
    raise_misuse_after(box, failure.message);
  }
  give_back(box);
  return result_error(failure_value(failure));
}

CAMLprim value sinter_wasm_store_instantiate_stub(value store, value module,
                                                  value sources) {
  CAMLparam3(store, module, sources);
  sinter_wasm_module *module_ptr = Module_val(module);
  struct box *box = Box_val(store);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  sinter_wasm_store *pointer = live_store(box);
  mlsize_t count = Wosize_val(sources);
  sinter_wasm_import *imports = NULL;
  uint8_t *names_buf = NULL;
  if (count > 0) {
    imports = calloc(count, sizeof(sinter_wasm_import));
    if (imports == NULL) {
      give_back(box);
      caml_raise_out_of_memory();
    }
    size_t names_total = 0;
    for (mlsize_t i = 0; i < count; i++) {
      value source = Field(sources, i);
      if (!Is_long(source) && Tag_val(source) == 0) {
        size_t len = caml_string_length(Field(source, 1));
        if (len > SIZE_MAX - names_total) {
          free(imports);
          give_back(box);
          caml_raise_out_of_memory();
        }
        names_total += len;
      }
    }
    if (names_total > 0) {
      names_buf = malloc(names_total);
      if (names_buf == NULL) {
        free(imports);
        give_back(box);
        caml_raise_out_of_memory();
      }
    }
    size_t offset = 0;
    for (mlsize_t i = 0; i < count; i++) {
      value source = Field(sources, i);
      if (Is_long(source)) {
        imports[i].kind = 2;
      } else if (Tag_val(source) == 0) {
        imports[i].kind = 0;
        imports[i].instance = (uint64_t)Long_val(Field(source, 0));
        size_t len = caml_string_length(Field(source, 1));
        imports[i].name_len = len;
        if (len > 0) {
          memcpy(names_buf + offset, String_val(Field(source, 1)), len);
          imports[i].name = names_buf + offset;
          offset += len;
        } else {
          imports[i].name = empty_bytes;
        }
      } else {
        imports[i].kind = 1;
        imports[i].mutable_ = Bool_val(Field(source, 0));
        imports[i].value = Int32_val(Field(source, 1));
      }
    }
  }
  uint64_t index = 0;
  sinter_wasm_failure failure = {SINTER_WASM_FAILURE_FAULT, {NULL, 0}};
  caml_enter_blocking_section_no_pending();
  int32_t code = sinter_wasm_store_instantiate(pointer, module_ptr, imports,
                                               count, &index, &failure);
  caml_leave_blocking_section();
  free(names_buf);
  free(imports);
  if (code == SINTER_WASM_DONE) {
    give_back(box);
    CAMLreturn(result_ok(Val_long(index)));
  }
  CAMLreturn(failed_after(box, code, failure));
}

CAMLprim value sinter_wasm_store_invoke_stub(value store, value instance,
                                             value name, value arguments,
                                             value result_type) {
  CAMLparam5(store, instance, name, arguments, result_type);
  CAMLlocal1(result);
  struct box *box = Box_val(store);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  sinter_wasm_store *pointer = live_store(box);
  uint64_t instance_index = (uint64_t)Long_val(instance);
  mlsize_t count = Wosize_val(arguments);
  sinter_wasm_value *given = values_of(arguments, count);
  if (count > 0 && given == NULL) {
    give_back(box);
    caml_raise_out_of_memory();
  }
  size_t name_len = 0;
  uint8_t *name_copy = NULL;
  const uint8_t *name_src = empty_bytes;
  if (!copy_bytes(name, &name_copy, &name_src, &name_len)) {
    free(given);
    give_back(box);
    caml_raise_out_of_memory();
  }
  uint32_t kind = (uint32_t)Int_val(result_type);
  sinter_wasm_value number = {0, 0};
  sinter_wasm_failure failure = {SINTER_WASM_FAILURE_FAULT, {NULL, 0}};
  caml_enter_blocking_section_no_pending();
  int32_t code = sinter_wasm_store_invoke(
      pointer, instance_index, name_src, name_len, given, count, kind, &number,
      &failure);
  caml_leave_blocking_section();
  free(name_copy);
  free(given);
  if (code == SINTER_WASM_DONE) {
    give_back(box);
    result = result_of(kind, number);
    CAMLreturn(result_ok(result));
  }
  CAMLreturn(failed_after(box, code, failure));
}

CAMLprim value sinter_wasm_store_grow_stub(value store, value instance,
                                           value part, value name,
                                           value delta) {
  CAMLparam5(store, instance, part, name, delta);
  struct box *box = Box_val(store);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  uint64_t previous = 0;
  sinter_wasm_failure failure = {SINTER_WASM_FAILURE_FAULT, {NULL, 0}};
  int32_t code = sinter_wasm_store_grow(
      live_store(box), (uint64_t)Long_val(instance), (uint32_t)Int_val(part),
      (const uint8_t *)String_val(name), caml_string_length(name),
      (uint64_t)Long_val(delta), &previous, &failure);
  if (code == SINTER_WASM_DONE) {
    give_back(box);
    CAMLreturn(result_ok(Val_long(previous)));
  }
  CAMLreturn(failed_after(box, code, failure));
}

CAMLprim value sinter_wasm_store_memory_size_stub(value store, value instance,
                                                  value name) {
  CAMLparam3(store, instance, name);
  struct box *box = Box_val(store);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  uint64_t size = 0;
  sinter_wasm_bytes message = {NULL, 0};
  int32_t code = sinter_wasm_store_memory_size(
      live_store(box), (uint64_t)Long_val(instance),
      (const uint8_t *)String_val(name), caml_string_length(name), &size,
      &message);
  check_after(box, code, message);
  give_back(box);
  CAMLreturn(result_ok(Val_long(size)));
}

CAMLprim value sinter_wasm_store_read_stub(value store, value instance,
                                           value name, value address,
                                           value length) {
  CAMLparam5(store, instance, name, address, length);
  CAMLlocal1(bytes);
  struct box *box = Box_val(store);
  sinter_wasm_bytes message = {NULL, 0};
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  int32_t code = sinter_wasm_store_read(
      live_store(box), (uint64_t)Long_val(instance),
      (const uint8_t *)String_val(name), caml_string_length(name),
      (uint64_t)Long_val(address), (uint64_t)Long_val(length), NULL, &message);
  check_after(box, code, message);
  give_back(box);
  bytes = caml_alloc_string((mlsize_t)Long_val(length));
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  code = sinter_wasm_store_read(
      live_store(box), (uint64_t)Long_val(instance),
      (const uint8_t *)String_val(name), caml_string_length(name),
      (uint64_t)Long_val(address), (uint64_t)Long_val(length),
      (uint8_t *)Bytes_val(bytes), &message);
  check_after(box, code, message);
  give_back(box);
  CAMLreturn(result_ok(bytes));
}

CAMLprim value sinter_wasm_store_write_stub(value store, value instance,
                                            value name, value address,
                                            value bytes) {
  CAMLparam5(store, instance, name, address, bytes);
  struct box *box = Box_val(store);
  if (!take(box)) {
    CAMLreturn(result_error(busy_failure));
  }
  sinter_wasm_bytes message = {NULL, 0};
  int32_t code = sinter_wasm_store_write(
      live_store(box), (uint64_t)Long_val(instance),
      (const uint8_t *)String_val(name), caml_string_length(name),
      (uint64_t)Long_val(address), (const uint8_t *)String_val(bytes),
      caml_string_length(bytes), &message);
  check_after(box, code, message);
  give_back(box);
  CAMLreturn(result_ok(Val_unit));
}
