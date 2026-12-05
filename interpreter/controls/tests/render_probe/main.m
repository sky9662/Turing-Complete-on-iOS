#import <Foundation/Foundation.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
static unsigned checks;
static void check(BOOL value){if(!value)abort();checks++;}
int main(int argc,char **argv) {
 @autoreleasepool {
    check(argc==3);check(setenv("TCI_RENDER_TEST_LIBRARY",argv[1],1)==0);
    void *provider=dlopen(argv[1],RTLD_NOW|RTLD_LOCAL);check(provider!=NULL);
    void *probe=dlopen(argv[2],RTLD_NOW|RTLD_LOCAL);check(probe!=NULL);
    void(*configure)(int)=dlsym(provider,"TCFixtureRenderCase");
    int(*queries)(void)=dlsym(provider,"TCFixtureRenderQueries");
    NSString *(*fingerprint)(void)=dlsym(provider,"TCFixtureRenderFingerprint");
    NSData *(*read)(void)=dlsym(probe,"TCRenderObservationForTest");check(configure&&queries&&fingerprint&&read);
    for(int mode=1;mode<=9;mode++) {
        configure(mode);NSString *before=fingerprint();NSData *raw=read();check(raw.length>0&&raw.length<=32768);
        NSDictionary *r=[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL];
        check(r&&[r[@"schema"] isEqual:@1]&&[r[@"geometry_mutated"] isEqual:@NO]);
        check([r[@"provider_supported"] isEqual:@YES]);check([before isEqual:fingerprint()]);
        if(mode==6){check([r[@"context_available"] isEqual:@NO]&&queries()==0);continue;}
        check([r[@"context_available"] isEqual:@YES]&&queries()==2&&[r[@"viewport_available"] isEqual:@YES]);
        if(mode==3){check([r[@"mesa_matches_host"] isEqual:@NO]&&[r[@"layer_matches_host"] isEqual:@NO]);check([r[@"mesa_drawable"][@"width"] isEqual:@1284]);}
        else if(mode==5){check(r[@"host_display_scale"]==NSNull.null&&r[@"mesa_matches_host"]==NSNull.null);}
        else {check([r[@"mesa_matches_host"] isEqual:@YES]&&[r[@"layer_matches_host"] isEqual:@YES]);}
        if(mode==4){check([r[@"gl_viewport"] isEqual:@[@25,@50,@400,@300]]&&[r[@"draw_framebuffer"] isEqual:@7]);}
        if(mode==7){check([r[@"best_resolution"] isEqual:@NO]&&[r[@"expected_drawable"][@"width"] isEqual:@428]);}
        if(mode==8){check(r[@"root_bounds"]==NSNull.null&&r[@"shim_window_frame"]==NSNull.null);}
        if(mode==9){check([r[@"shim_backing_scale"] isEqual:@2]&&[r[@"host_display_scale"] isEqual:@3]);}
    }
    printf("Render observation: %u real provider/API,2x/3x,stale resize,subviewport/FBO,nonfinite,no-context,low-DPI,detached host,scale disagreement and unchanged-state checks PASS\n",checks);
 }
 return 0;
}
