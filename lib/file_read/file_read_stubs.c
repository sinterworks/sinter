/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

/* @cites file-read-calls */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>

static value open_at(int directory, value name, int flags) {
  CAMLparam1(name);
  caml_unix_check_path(name, "openat");
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section_no_pending();
  int handle = openat(directory, copy, flags);
  int error = handle == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (handle == -1) {
    caml_unix_error(error, "openat", name);
  }
  CAMLreturn(Val_int(handle));
}

CAMLprim value sinter_file_read_open_root(value path) {
  return open_at(AT_FDCWD, path, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
}

CAMLprim value sinter_file_read_open_directory(value directory, value name) {
  return open_at(Int_val(directory), name,
                 O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
}

CAMLprim value sinter_file_read_open_file(value directory, value name) {
  return open_at(Int_val(directory), name,
                 O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
}

CAMLprim value sinter_file_read_kind_at(value directory, value name) {
  CAMLparam2(directory, name);
  struct stat status;
  caml_unix_check_path(name, "fstatat");
  int fd = Int_val(directory);
  char *copy = caml_stat_strdup(String_val(name));
  caml_enter_blocking_section_no_pending();
  int outcome = fstatat(fd, copy, &status, AT_SYMLINK_NOFOLLOW);
  int error = outcome == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (outcome == -1) {
    caml_unix_error(error, "fstatat", name);
  }
  switch (status.st_mode & S_IFMT) {
  case S_IFDIR:
    CAMLreturn(Val_int(0));
  case S_IFREG:
    CAMLreturn(Val_int(1));
  case S_IFLNK:
    CAMLreturn(Val_int(2));
  default:
    CAMLreturn(Val_int(3));
  }
}

static int unsupported(int error) {
#ifdef ENOTSUP
  if (error == ENOTSUP) {
    return 1;
  }
#endif
  return error == ENOSYS || error == EOPNOTSUPP || error == EINVAL;
}

CAMLprim value sinter_file_read_check_search(value directory) {
  CAMLparam1(directory);
  int fd = Int_val(directory);
  const char *call = "faccessat";
  caml_enter_blocking_section();
  int outcome = faccessat(fd, ".", X_OK, AT_EACCESS);
  int error = outcome == -1 ? errno : 0;
  if (outcome == -1 && unsupported(error)) {
    struct stat status;
    call = "fstatat";
    outcome = fstatat(fd, ".", &status, AT_SYMLINK_NOFOLLOW);
    error = outcome == -1 ? errno : 0;
  }
  caml_leave_blocking_section();
  if (outcome == -1) {
    caml_unix_error(error, call, Nothing);
  }
  CAMLreturn(Val_unit);
}

static void free_names(char **names, size_t count) {
  for (size_t i = 0; i < count; i++) {
    free(names[i]);
  }
  free(names);
}

CAMLprim value sinter_file_read_list(value directory) {
  CAMLparam1(directory);
  CAMLlocal3(list, name, cell);
  int fd = Int_val(directory);
  char **names = NULL;
  size_t count = 0;
  size_t room = 0;
  int error = 0;
  const char *call = NULL;
  caml_enter_blocking_section();
  DIR *listing = NULL;
  int copy = fcntl(fd, F_DUPFD_CLOEXEC, 0);
  if (copy == -1) {
    error = errno;
    call = "fcntl";
  } else {
    listing = fdopendir(copy);
    if (listing == NULL) {
      error = errno;
      call = "fdopendir";
      close(copy);
    }
  }
  if (listing != NULL) {
    rewinddir(listing);
    for (;;) {
      errno = 0;
      struct dirent *entry = readdir(listing);
      if (entry == NULL) {
        error = errno;
        call = "readdir";
        break;
      }
      if (count == room) {
        if (room > SIZE_MAX / (2 * sizeof *names)) {
          error = ENOMEM;
          call = "readdir";
          break;
        }
        size_t larger = room == 0 ? 64 : 2 * room;
        char **grown = realloc(names, larger * sizeof *names);
        if (grown == NULL) {
          error = ENOMEM;
          call = "readdir";
          break;
        }
        names = grown;
        room = larger;
      }
      names[count] = strdup(entry->d_name);
      if (names[count] == NULL) {
        error = ENOMEM;
        call = "readdir";
        break;
      }
      count++;
    }
    closedir(listing);
  }
  caml_leave_blocking_section();
  if (error != 0) {
    free_names(names, count);
    caml_unix_error(error, call, Nothing);
  }
  list = Val_emptylist;
  for (size_t i = 0; i < count; i++) {
    name = caml_copy_string(names[i]);
    free(names[i]);
    names[i] = NULL;
    cell = caml_alloc_small(2, Tag_cons);
    Field(cell, 0) = name;
    Field(cell, 1) = list;
    list = cell;
  }
  free_names(names, count);
  CAMLreturn(list);
}

CAMLprim value sinter_file_read_eilseq(value unit) {
  (void)unit;
  return Val_int(EILSEQ);
}

CAMLprim value sinter_file_read_estale(value unit) {
  (void)unit;
  return Val_int(ESTALE);
}

CAMLprim value sinter_file_read_enotsup(value unit) {
  (void)unit;
#ifdef ENOTSUP
  return Val_int(ENOTSUP);
#else
  return Val_int(EOPNOTSUPP);
#endif
}
