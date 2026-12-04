// Independent confinement/preservation fixtures; only self-created temp dirs.
#define _POSIX_C_SOURCE 200809L
#define _DARWIN_C_SOURCE
#include "../steam/SecureInstallTree.h"
#include <assert.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>
static int descriptor_count(void) {
    int result=0;for(int fd=0;fd<1024;++fd)if(fcntl(fd,F_GETFD)>=0)++result;return result;
}
int main(void) {
    char root_name[]="/tmp/tc-install-root-XXXXXX",outside_name[]="/tmp/tc-install-outside-XXXXXX";
    assert(mkdtemp(root_name) && mkdtemp(outside_name));
    int root=TCInstallOpenRoot(root_name),outside=TCInstallOpenRoot(outside_name);assert(root>=0 && outside>=0);
    int sentinel=TCInstallFile(outside,"sentinel",8);assert(sentinel>=0);
    assert(pwrite(sentinel,"original",8,0)==8);close(sentinel);
    int directory=TCInstallDirectory(root,"Game.app/Contents",1);assert(directory>=0);
    uint64_t device=0,inode=0;assert(TCInstallIdentity(directory,&device,&inode)==0 && inode!=0);close(directory);
    int file=TCInstallFile(root,"Game.app/Contents/file",3);assert(file>=0);
    assert(pwrite(file,"abc",3,0)==3);close(file);
    file=TCInstallFile(root,"Game.app/Contents/file",3);char bytes[8]={0};
    assert(file>=0 && pread(file,bytes,3,0)==3 && !memcmp(bytes,"abc",3));close(file);
    uint64_t length=0;
    assert(TCInstallCreateFile(root,"Game.app/Contents/file")<0);
    int exclusive=TCInstallCreateFile(root,"exclusive.new");assert(exclusive>=0);
    assert(write(exclusive,"keep",4)==4);close(exclusive);
    assert(TCInstallCreateFile(root,"exclusive.new")<0);
    exclusive=TCInstallReadFile(root,"exclusive.new",4,&length);
    assert(exclusive>=0 && length==4 && read(exclusive,bytes,4)==4 && !memcmp(bytes,"keep",4));close(exclusive);
    assert(unlinkat(root,"exclusive.new",0)==0);
    file=TCInstallReadFile(root,"Game.app/Contents/file",3,&length);
    assert(file>=0 && length==3 && read(file,bytes,3)==3 && !memcmp(bytes,"abc",3));close(file);
    assert(TCInstallReadFile(root,"Game.app/Contents/file",2,&length)<0 && length==0);
    assert(TCInstallReadFile(root,"missing",8,&length)<0 && length==0);
    assert(TCInstallFile(root,"Game.app/Contents",0)<0);
    const char *invalid[]={"", "/absolute", "../escape", "a/../escape", "a/./b", "a//b", "a/", "a\\b", "a\nb"};
    int before=descriptor_count();
    for(unsigned repeat=0;repeat<100;++repeat) {
        for(size_t i=0;i<sizeof(invalid)/sizeof(*invalid);++i) {
            assert(TCInstallFile(root,invalid[i],0)<0);
            assert(TCInstallCreateFile(root,invalid[i])<0);
            assert(TCInstallDirectory(root,invalid[i],1)<0);
            assert(TCInstallReadFile(root,invalid[i],8,&length)<0 && length==0);
        }
    }
    assert(descriptor_count()==before);
    assert(TCInstallFile(root,"huge",UINT64_MAX)<0);
    assert(mkfifoat(root,"fifo",0600)==0 && TCInstallFile(root,"fifo",0)<0);
    assert(TCInstallReadFile(root,"fifo",8,&length)<0);
    assert(symlinkat(outside_name,root,"outside") == 0);
    assert(TCInstallFile(root,"outside/sentinel",0)<0);
    assert(TCInstallCreateFile(root,"outside/sentinel")<0);
    assert(TCInstallReadFile(root,"outside/sentinel",8,&length)<0);
    assert(TCInstallDirectory(root,"outside",1)<0);
    char target[4096];snprintf(target,sizeof target,"%s/sentinel",outside_name);
    assert(symlinkat(target,root,"final-link")==0 && TCInstallFile(root,"final-link",0)<0);
    assert(TCInstallCreateFile(root,"final-link")<0);
    assert(linkat(outside,"sentinel",root,"hard-link",0)==0 && TCInstallFile(root,"hard-link",0)<0);
    assert(TCInstallReadFile(root,"final-link",8,&length)<0 && TCInstallReadFile(root,"hard-link",8,&length)<0);
    sentinel=openat(outside,"sentinel",O_RDONLY);assert(sentinel>=0);
    memset(bytes,0,sizeof bytes);assert(read(sentinel,bytes,8)==8 && !memcmp(bytes,"original",8));close(sentinel);
    assert(TCInstallLink(root,"Game.app/alias","Contents/file")==0);
    assert(TCInstallLink(root,"Game.app/alias","Contents/file")==0);
    assert(TCInstallLink(root,"Game.app/alias","different")<0);
    assert(TCInstallLink(root,"bad-link","/outside")<0);
    assert(TCInstallFile(root,"Game.app/alias",0)<0);
    assert(descriptor_count()==before);
    assert(unlinkat(root,"Game.app/alias",0)==0);
    assert(unlinkat(root,"Game.app/Contents/file",0)==0);
    assert(unlinkat(root,"Game.app/Contents",AT_REMOVEDIR)==0);
    assert(unlinkat(root,"Game.app",AT_REMOVEDIR)==0);
    assert(unlinkat(root,"outside",0)==0 && unlinkat(root,"final-link",0)==0 && unlinkat(root,"hard-link",0)==0);
    assert(unlinkat(root,"fifo",0)==0);
    assert(unlinkat(outside,"sentinel",0)==0);close(root);close(outside);
    assert(rmdir(root_name)==0 && rmdir(outside_name)==0);
    puts("PASS: staged root no-follow paths, resume bytes, symlink/hardlink outside preservation, limits and descriptor cleanup");
}
