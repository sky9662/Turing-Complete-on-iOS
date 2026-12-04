// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662.
#ifndef TC_SECURE_INSTALL_TREE_H
#define TC_SECURE_INSTALL_TREE_H
#include <stdint.h>
// Returned descriptors belong to the caller. Parents/final entries are opened
// with no-follow flags; regular files must be owned, unshared regular inodes.
int TCInstallOpenRoot(const char *absolute_path);
int TCInstallDirectory(int root,const char *relative,int create);
int TCInstallFile(int root,const char *relative,uint64_t size);
// Creates a new empty owned regular file, refusing every existing final entry.
int TCInstallCreateFile(int root,const char *relative);
// No create/truncate. Rejects links, special files, shared inodes and size above
// maximum; returns the observed size through length on success.
int TCInstallReadFile(int root,const char *relative,uint64_t maximum,uint64_t *length);
int TCInstallIdentity(int fd,uint64_t *device,uint64_t *inode);
// Caller MUST validate the complete selected manifest's symlink graph first.
// This primitive prevents following write parents, not graph escapes through
// arbitrary link targets. Existing links must already match the exact target.
int TCInstallLink(int root,const char *relative,const char *target);
#endif
