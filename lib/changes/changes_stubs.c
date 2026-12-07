/* SPDX-License-Identifier: Apache-2.0 */
/* Copyright 2026 The Sinter Authors */

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <caml/alloc.h>
#include <caml/memory.h>
#include <caml/mlvalues.h>
#include <caml/signals.h>
#include <caml/unixsupport.h>

static int kind_code(const struct stat *status) {
  switch (status->st_mode & S_IFMT) {
  case S_IFDIR:
    return 0;
  case S_IFREG:
    return (status->st_mode & S_IXUSR) ? 2 : 1;
  case S_IFLNK:
    return 3;
  default:
    return 4;
  }
}

static char *copy_name(value name, const char *call) {
  caml_unix_check_path(name, call);
  return caml_stat_strdup(String_val(name));
}

CAMLprim value sinter_changes_open_root(value path) {
  CAMLparam1(path);
  char *copy = copy_name(path, "open");
  caml_enter_blocking_section_no_pending();
  int handle = openat(AT_FDCWD, copy, O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  int error = handle == -1 ? errno : 0;
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (handle == -1) {
    caml_unix_error(error, "open", path);
  }
  CAMLreturn(Val_int(handle));
}

CAMLprim value sinter_changes_open_directory(value directory, value path) {
  CAMLparam2(directory, path);
  int start = Int_val(directory);
  char *copy = copy_name(path, "openat");
  caml_enter_blocking_section_no_pending();
  int handle = fcntl(start, F_DUPFD_CLOEXEC, 0);
  int error = handle == -1 ? errno : 0;
  char *part = copy;
  while (handle != -1 && *part != '\0') {
    char *slash = strchr(part, '/');
    if (slash != NULL) {
      *slash = '\0';
    }
    int next = -1;
    if (strcmp(part, ".") == 0 || strcmp(part, "..") == 0) {
      error = EINVAL;
    } else {
      next = openat(handle, part,
                    O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
      error = next == -1 ? errno : 0;
    }
    close(handle);
    handle = next;
    part = slash == NULL ? part + strlen(part) : slash + 1;
  }
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (handle == -1) {
    caml_unix_error(error, "openat", path);
  }
  CAMLreturn(Val_int(handle));
}

static void free_names(char **names, size_t count) {
  for (size_t i = 0; i < count; i++) {
    free(names[i]);
  }
  free(names);
}

CAMLprim value sinter_changes_list(value directory) {
  CAMLparam1(directory);
  CAMLlocal4(list, name, pair, cell);
  int fd = Int_val(directory);
  char **names = NULL;
  int *kinds = NULL;
  size_t count = 0;
  size_t room = 0;
  int error = 0;
  caml_enter_blocking_section();
  DIR *listing = NULL;
  int copy = fcntl(fd, F_DUPFD_CLOEXEC, 0);
  if (copy == -1) {
    error = errno;
  } else {
    listing = fdopendir(copy);
    if (listing == NULL) {
      error = errno;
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
        break;
      }
      if (strcmp(entry->d_name, ".") == 0 || strcmp(entry->d_name, "..") == 0) {
        continue;
      }
      struct stat status;
      if (fstatat(fd, entry->d_name, &status, AT_SYMLINK_NOFOLLOW) == -1) {
        if (errno == ENOENT) {
          continue;
        }
        error = errno;
        break;
      }
      if (count == room) {
        if (room > SIZE_MAX / (2 * sizeof *names)) {
          error = ENOMEM;
          break;
        }
        size_t larger = room == 0 ? 64 : 2 * room;
        char **grown = realloc(names, larger * sizeof *names);
        if (grown == NULL) {
          error = ENOMEM;
          break;
        }
        names = grown;
        int *grown_kinds = realloc(kinds, larger * sizeof *kinds);
        if (grown_kinds == NULL) {
          error = ENOMEM;
          break;
        }
        kinds = grown_kinds;
        room = larger;
      }
      names[count] = strdup(entry->d_name);
      if (names[count] == NULL) {
        error = ENOMEM;
        break;
      }
      kinds[count] = kind_code(&status);
      count++;
    }
    closedir(listing);
  }
  caml_leave_blocking_section();
  if (error != 0) {
    free_names(names, count);
    free(kinds);
    caml_unix_error(error, "readdir", Nothing);
  }
  list = Val_emptylist;
  for (size_t i = 0; i < count; i++) {
    name = caml_copy_string(names[i]);
    free(names[i]);
    names[i] = NULL;
    pair = caml_alloc_small(2, 0);
    Field(pair, 0) = name;
    Field(pair, 1) = Val_int(kinds[i]);
    cell = caml_alloc_small(2, Tag_cons);
    Field(cell, 0) = pair;
    Field(cell, 1) = list;
    list = cell;
  }
  free_names(names, count);
  free(kinds);
  CAMLreturn(list);
}

CAMLprim value sinter_changes_read_link(value directory, value name) {
  CAMLparam2(directory, name);
  CAMLlocal1(target);
  int fd = Int_val(directory);
  char *copy = copy_name(name, "readlinkat");
  size_t room = 256;
  char *buffer = NULL;
  ssize_t length = -1;
  int error = 0;
  caml_enter_blocking_section_no_pending();
  for (;;) {
    char *grown = realloc(buffer, room);
    if (grown == NULL) {
      error = ENOMEM;
      break;
    }
    buffer = grown;
    length = readlinkat(fd, copy, buffer, room);
    if (length == -1) {
      error = errno;
      break;
    }
    if ((size_t)length < room) {
      break;
    }
    if (room > SIZE_MAX / 2) {
      error = ENAMETOOLONG;
      length = -1;
      break;
    }
    room = 2 * room;
  }
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (error != 0) {
    free(buffer);
    caml_unix_error(error, "readlinkat", name);
  }
  target = caml_alloc_initialized_string((mlsize_t)length, buffer);
  free(buffer);
  CAMLreturn(target);
}

static int not_openable(int error) {
  switch (error) {
  case ENOENT:
  case ELOOP:
  case ENOTDIR:
#ifdef EOPNOTSUPP
  case EOPNOTSUPP:
#endif
#if defined(ENOTSUP) && (!defined(EOPNOTSUPP) || ENOTSUP != EOPNOTSUPP)
  case ENOTSUP:
#endif
  case ENXIO:
    return 1;
  default:
    return 0;
  }
}

CAMLprim value sinter_changes_read_file(value directory, value name) {
  CAMLparam2(directory, name);
  CAMLlocal2(content, some);
  int fd = Int_val(directory);
  char *copy = copy_name(name, "openat");
  char *buffer = NULL;
  size_t length = 0;
  int regular = 0;
  int error = 0;
  const char *call = "openat";
  caml_enter_blocking_section_no_pending();
  int file = openat(fd, copy,
                    O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_NOCTTY | O_CLOEXEC);
  if (file == -1) {
    error = errno;
  } else {
    struct stat status;
    if (fstat(file, &status) == -1) {
      error = errno;
      call = "fstat";
    } else if ((status.st_mode & S_IFMT) == S_IFREG) {
      regular = 1;
      size_t room = status.st_size > 0 ? (size_t)status.st_size + 1 : 4096;
      buffer = malloc(room);
      if (buffer == NULL) {
        error = ENOMEM;
      }
      while (buffer != NULL && error == 0) {
        if (length == room) {
          if (room > SIZE_MAX / 2) {
            error = EFBIG;
            break;
          }
          char *grown = realloc(buffer, 2 * room);
          if (grown == NULL) {
            error = ENOMEM;
            break;
          }
          buffer = grown;
          room = 2 * room;
        }
        ssize_t got = read(file, buffer + length, room - length);
        if (got == -1) {
          if (errno != EINTR) {
            error = errno;
            call = "read";
          }
        } else if (got == 0) {
          break;
        } else {
          length += (size_t)got;
        }
      }
    }
    close(file);
  }
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (file == -1 && not_openable(error)) {
    CAMLreturn(Val_none);
  }
  if (error != 0) {
    free(buffer);
    caml_unix_error(error, call, name);
  }
  if (!regular) {
    CAMLreturn(Val_none);
  }
  content = caml_alloc_initialized_string((mlsize_t)length, buffer);
  free(buffer);
  some = caml_alloc_some(content);
  CAMLreturn(some);
}

#if !defined(MSG_NOSIGNAL) && !defined(SO_NOSIGPIPE)
#error "the system offers neither MSG_NOSIGNAL nor SO_NOSIGPIPE"
#endif

#ifdef MSG_NOSIGNAL
#define SEND_FLAGS MSG_NOSIGNAL
#else
#define SEND_FLAGS 0
#endif

CAMLprim value sinter_changes_socket_pair(value unit) {
  CAMLparam1(unit);
  CAMLlocal1(pair);
  int ends[2] = {-1, -1};
  int error = 0;
  caml_enter_blocking_section();
#ifdef SOCK_CLOEXEC
  int made = socketpair(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0, ends);
#else
  int made = socketpair(AF_UNIX, SOCK_STREAM, 0, ends);
#endif
  if (made == -1) {
    error = errno;
  }
  for (int i = 0; i < 2 && error == 0; i++) {
#ifndef SOCK_CLOEXEC
    if (fcntl(ends[i], F_SETFD, FD_CLOEXEC) == -1) {
      error = errno;
    }
#endif
#ifdef SO_NOSIGPIPE
    int one = 1;
    if (error == 0 &&
        setsockopt(ends[i], SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof one) == -1) {
      error = errno;
    }
#endif
  }
  if (made != -1 && error != 0) {
    close(ends[0]);
    close(ends[1]);
  }
  caml_leave_blocking_section();
  if (error != 0) {
    caml_unix_error(error, "socketpair", Nothing);
  }
  pair = caml_alloc_small(2, 0);
  Field(pair, 0) = Val_int(ends[0]);
  Field(pair, 1) = Val_int(ends[1]);
  CAMLreturn(pair);
}

CAMLprim value sinter_changes_send(value socket, value data) {
  CAMLparam2(socket, data);
  int fd = Int_val(socket);
  size_t length = caml_string_length(data);
  char *copy = caml_stat_alloc(length + 1);
  memcpy(copy, String_val(data), length);
  size_t sent = 0;
  int error = 0;
  caml_enter_blocking_section_no_pending();
  while (sent < length) {
    ssize_t count = send(fd, copy + sent, length - sent, SEND_FLAGS);
    if (count == -1) {
      if (errno != EINTR) {
        error = errno;
        break;
      }
    } else {
      sent += (size_t)count;
    }
  }
  caml_leave_blocking_section();
  caml_stat_free(copy);
  if (error != 0) {
    caml_unix_error(error, "send", Nothing);
  }
  CAMLreturn(Val_unit);
}

CAMLprim value sinter_changes_read(value descriptor) {
  CAMLparam1(descriptor);
  char buffer[UNIX_BUFFER_SIZE];
  int fd = Int_val(descriptor);
  caml_enter_blocking_section_no_pending();
  ssize_t count = read(fd, buffer, sizeof buffer);
  int error = count == -1 ? errno : 0;
  caml_leave_blocking_section();
  if (count == -1) {
    caml_unix_error(error, "read", Nothing);
  }
  CAMLreturn(caml_alloc_initialized_string((mlsize_t)count, buffer));
}
