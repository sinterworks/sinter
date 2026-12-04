/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

/* @cites file-read-calls */

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>

CAMLprim value sinter_store_fs_mkdir_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "mkdirat");
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section();
  int outcome = mkdirat(Int_val(directory), copy, 0777);
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (outcome == -1) {
    caml_uerror("mkdirat", name);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_store_fs_create_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "openat");
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section();
  int handle =
      openat(Int_val(directory), copy,
             O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_NOCTTY | O_CLOEXEC,
             0666);
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (handle == -1) {
    caml_uerror("openat", name);
  }
  CAMLreturn(Val_int(handle));
}

CAMLprim value sinter_store_fs_rename_at(value directory, value source,
                                         value target) {
  CAMLparam3(directory, source, target);
  caml_unix_check_path(source, "renameat");
  caml_unix_check_path(target, "renameat");
  char *from = caml_stat_strdup(String_val(source));
  char *to = caml_stat_strdup(String_val(target));
  caml_enter_blocking_section();
  int outcome = renameat(Int_val(directory), from, Int_val(directory), to);
  caml_leave_blocking_section();
  caml_stat_free(from);
  caml_stat_free(to);
  if (outcome == -1) {
    caml_uerror("renameat", target);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_store_fs_unlink_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "unlinkat");
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section();
  int outcome = unlinkat(Int_val(directory), copy, 0);
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (outcome == -1) {
    caml_uerror("unlinkat", name);
  }
  CAMLreturn(Val_unit);
}
