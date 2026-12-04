// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662. Ordinary app-sandbox POSIX I/O, no platform changes.
#define _POSIX_C_SOURCE 200809L
#define _DARWIN_C_SOURCE
#include "SecureInstallTree.h"
#include <errno.h>
#include <fcntl.h>
#include <stddef.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static int owned(int fd,int directory) {
    struct stat st;
    if (fstat(fd,&st) != 0) return -1;
    if (st.st_uid != geteuid() || (directory ? !S_ISDIR(st.st_mode) : !S_ISREG(st.st_mode)) ||
        (!directory && st.st_nlink != 1)) { errno=EPERM;return -1; }
    return 0;
}
static int valid(const char *path) {
    if (!path) { errno=EINVAL;return 0; }
    size_t length=strnlen(path,4097),start=0,depth=0;
    if (!length || length>4096 || path[0]=='/') { errno=EINVAL;return 0; }
    for (size_t i=0;i<=length;++i) {
        if (i<length && path[i]!='/') {
            unsigned char c=(unsigned char)path[i];
            if (c<32 || c==127 || c=='\\') { errno=EINVAL;return 0; }
            continue;
        }
        size_t size=i-start;
        if (!size || size>255 || (size==1 && path[start]=='.') ||
            (size==2 && path[start]=='.' && path[start+1]=='.') || ++depth>128) { errno=EINVAL;return 0; }
        start=i+1;
    }
    return 1;
}
int TCInstallOpenRoot(const char *path) {
    if (!path || path[0]!='/') { errno=EINVAL;return -1; }
    int fd=open(path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    if (fd>=0 && owned(fd,1)!=0) { int error=errno;close(fd);errno=error;return -1; }
    return fd;
}
static int parent(int root,const char *path,int create,char storage[4097],char **leaf) {
    if (!valid(path) || owned(root,1)!=0) return -1;
    memcpy(storage,path,strlen(path)+1);
    int current=dup(root);if(current<0)return -1;
    if (fcntl(current,F_SETFD,FD_CLOEXEC)!=0) { int error=errno;close(current);errno=error;return -1; }
    char *part=storage,*slash;
    while ((slash=strchr(part,'/'))!=NULL) {
        *slash=0;
        if (create && mkdirat(current,part,0700)!=0 && errno!=EEXIST) { int error=errno;close(current);errno=error;return -1; }
        int next=openat(current,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
        int error=errno;close(current);
        if (next<0) { errno=error;return -1; }
        if (owned(next,1)!=0) { error=errno;close(next);errno=error;return -1; }
        current=next;part=slash+1;
    }
    *leaf=part;return current;
}
int TCInstallDirectory(int root,const char *path,int create) {
    char storage[4097],*leaf;int directory=parent(root,path,create,storage,&leaf);
    if(directory<0)return -1;
    if(create && mkdirat(directory,leaf,0700)!=0 && errno!=EEXIST) { int error=errno;close(directory);errno=error;return -1; }
    int fd=openat(directory,leaf,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    int error=errno;close(directory);
    if(fd<0) { errno=error;return -1; }
    if(owned(fd,1)!=0) { error=errno;close(fd);errno=error;return -1; }
    return fd;
}
int TCInstallFile(int root,const char *path,uint64_t size) {
    if(size>64ULL*1024*1024*1024) { errno=EFBIG;return -1; }
    char storage[4097],*leaf;int directory=parent(root,path,1,storage,&leaf);
    if(directory<0)return -1;
    // Do not truncate before checking ownership, kind and hard-link count.
    int fd=openat(directory,leaf,O_RDWR|O_CREAT|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK,0600);
    int error=errno;close(directory);
    if(fd<0) { errno=error;return -1; }
    if(owned(fd,0)!=0 || ftruncate(fd,(off_t)size)!=0) { error=errno;close(fd);errno=error;return -1; }
    return fd;
}
int TCInstallCreateFile(int root,const char *path) {
    char storage[4097],*leaf;int directory=parent(root,path,1,storage,&leaf);
    if(directory<0)return -1;
    int fd=openat(directory,leaf,O_RDWR|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
    int error=errno;close(directory);
    if(fd<0) { errno=error;return -1; }
    if(owned(fd,0)!=0) { error=errno;close(fd);errno=error;return -1; }
    return fd;
}
int TCInstallIdentity(int fd,uint64_t *device,uint64_t *inode) {
    struct stat st;if(fstat(fd,&st)!=0)return -1;
    if(device)*device=(uint64_t)st.st_dev;if(inode)*inode=(uint64_t)st.st_ino;return 0;
}
int TCInstallReadFile(int root,const char *path,uint64_t maximum,uint64_t *length) {
    if(length)*length=0;
    char storage[4097],*leaf;int directory=parent(root,path,0,storage,&leaf);
    if(directory<0)return -1;
    int fd=openat(directory,leaf,O_RDONLY|O_NOFOLLOW|O_CLOEXEC|O_NONBLOCK);
    int error=errno;close(directory);
    if(fd<0) { errno=error;return -1; }
    struct stat st;
    if(owned(fd,0)!=0 || fstat(fd,&st)!=0) { error=errno;close(fd);errno=error;return -1; }
    if(st.st_size<0 || (uint64_t)st.st_size>maximum) { close(fd);errno=EFBIG;return -1; }
    if(length)*length=(uint64_t)st.st_size;
    return fd;
}
int TCInstallLink(int root,const char *path,const char *target) {
    if(!target || !*target || target[0]=='/' || strnlen(target,4097)>4096) { errno=EINVAL;return -1; }
    for(const unsigned char *p=(const unsigned char *)target;*p;++p) {
        if(*p<32 || *p==127 || *p=='\\') { errno=EINVAL;return -1; }
    }
    char storage[4097],*leaf;int directory=parent(root,path,1,storage,&leaf);
    if(directory<0)return -1;
    int rc=symlinkat(target,directory,leaf),error=errno;
    if(rc!=0 && error==EEXIST) {
        char buffer[4097];ssize_t size=readlinkat(directory,leaf,buffer,sizeof(buffer));
        if(size>=0 && (size_t)size==strlen(target) && memcmp(buffer,target,(size_t)size)==0)rc=0;
        else error=EINVAL;
    }
    close(directory);if(rc!=0)errno=error;return rc;
}
