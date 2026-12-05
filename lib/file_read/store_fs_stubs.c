/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

/* @cites file-read-calls */

#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/fail.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>

CAMLprim value sinter_store_fs_mkdir_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "mkdirat");
  int fd = Int_val(directory);
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section_no_pending();
  int outcome = mkdirat(fd, copy, 0777);
  int error = outcome == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (outcome == -1) {
    caml_unix_error(error, "mkdirat", name);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_store_fs_create_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "openat");
  int fd = Int_val(directory);
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section_no_pending();
  int handle =
      openat(fd, copy,
             O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_NOCTTY | O_CLOEXEC,
             0666);
  int error = handle == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (handle == -1) {
    caml_unix_error(error, "openat", name);
  }
  CAMLreturn(Val_int(handle));
}

CAMLprim value sinter_store_fs_rename_at(value directory, value source,
                                         value target) {
  CAMLparam3(directory, source, target);
  caml_unix_check_path(source, "renameat");
  caml_unix_check_path(target, "renameat");
  int fd = Int_val(directory);
  char *from = caml_stat_strdup(String_val(source));
  char *to = caml_stat_strdup_noexc(String_val(target));
  if (to == NULL) {
    caml_stat_free(from);
    caml_raise_out_of_memory();
  }
  caml_enter_blocking_section_no_pending();
  int outcome = renameat(fd, from, fd, to);
  int error = outcome == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(from);
  caml_stat_free(to);
  if (outcome == -1) {
    caml_unix_error(error, "renameat", target);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_store_fs_unlink_at(value directory, value name) {
  CAMLparam2(directory, name);
  caml_unix_check_path(name, "unlinkat");
  int fd = Int_val(directory);
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section_no_pending();
  int outcome = unlinkat(fd, copy, 0);
  int error = outcome == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (outcome == -1) {
    caml_unix_error(error, "unlinkat", name);
  }
  CAMLreturn(Val_unit);
}
