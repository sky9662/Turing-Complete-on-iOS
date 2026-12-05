// SPDX-License-Identifier: GPL-3.0-only
// An ordinary source-only UIKit app. SDKs are signed before installation.
#import <UIKit/UIKit.h>
extern void *TCMakeSetupController(void);
@interface TCSetupSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(strong,nonatomic) UIWindow *window;
@end
@implementation TCSetupSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)options {
    (void)session;(void)options;
    if(![scene isKindOfClass:UIWindowScene.class])return;
    self.window=[[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController=CFBridgingRelease(TCMakeSetupController());
    [self.window makeKeyAndVisible];
}
@end
@interface TCSetupAppDelegate : UIResponder <UIApplicationDelegate> @end
@implementation TCSetupAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
    (void)app;(void)options;return YES;
}
@end
int main(int argc,char *argv[]) {
    @autoreleasepool{return UIApplicationMain(argc,argv,nil,NSStringFromClass(TCSetupAppDelegate.class));}
}
