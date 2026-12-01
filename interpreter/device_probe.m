#import <UIKit/UIKit.h>
#import "device_probe.h"

@interface TCProbeJournal : NSObject
@property(nonatomic, readonly) NSString *contents;
- (instancetype)initWithContents:(NSString *)contents;
- (BOOL)append:(NSString *)message;
@end

@implementation TCProbeJournal {
    NSURL *_file;
    NSISO8601DateFormatter *_dates;
}

- (instancetype)initWithContents:(NSString *)contents {
    self = [super init];
    if (self) {
        NSURL *applicationSupport = [[NSFileManager defaultManager]
            URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
        _file = [applicationSupport URLByAppendingPathComponent:@"TCVIXLProbe-v3.log" isDirectory:NO];
        _dates = [NSISO8601DateFormatter new];
        if (contents) {
            _contents = [contents copy];
        } else {
            NSError *error = nil;
            _contents = [NSString stringWithContentsOfURL:_file
                                                 encoding:NSUTF8StringEncoding error:&error];
            if (!_contents && [error.domain isEqualToString:NSCocoaErrorDomain] &&
                error.code == NSFileReadNoSuchFileError) {
                _contents = @"";
            }
        }
    }
    return self;
}

- (BOOL)append:(NSString *)message {
    if (!_file || !_contents) return NO;
    if (![[NSFileManager defaultManager]
          createDirectoryAtURL:_file.URLByDeletingLastPathComponent
          withIntermediateDirectories:YES attributes:nil error:NULL]) return NO;
    NSString *line = [NSString stringWithFormat:@"%@  %@\n", [_dates stringFromDate:NSDate.date], message];
    NSString *updated = [_contents stringByAppendingString:line];
    if (![updated writeToURL:_file atomically:YES encoding:NSUTF8StringEncoding error:NULL]) return NO;
    _contents = updated;
    return YES;
}
@end

static int TCPersistCheckpoint(void *context, const char *message) {
    TCProbeJournal *journal = (__bridge TCProbeJournal *)context;
    return [journal append:[NSString stringWithUTF8String:message]];
}

@interface TCProbeViewController : UIViewController
@end

@implementation TCProbeViewController {
    NSString *_history;
    UILabel *_status;
    UITextView *_log;
    UIButton *_run;
    UIButton *_copy;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UILabel *title = [UILabel new];
    title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    title.adjustsFontForContentSizeCategory = YES;
    title.text = @"VIXL diagnostics · No JIT";

    _status = [UILabel new];
    _status.numberOfLines = 0;
    _status.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _status.adjustsFontForContentSizeCategory = YES;

    _log = [UITextView new];
    _log.editable = NO;
    _log.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _log.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    _log.accessibilityLabel = @"Saved diagnostic log";

    _run = [UIButton buttonWithType:UIButtonTypeSystem];
    [_run setTitle:@"Run a stage" forState:UIControlStateNormal];
    NSMutableArray<UIAction *> *actions = [NSMutableArray new];
    NSArray<NSString *> *stageTitles = @[
        @"1. Decoder", @"2. Stack allocation", @"3. Simulator construction",
        @"4. Single MUL + RET", @"5. Correctness fixtures", @"6. 10,000-call benchmark",
        @"7. Circuit-state workload", @"8. Cell-update benchmark",
        @"9. Owned region dispatch"
    ];
    __weak TCProbeViewController *weakSelf = self;
    for (NSUInteger i = 0; i < stageTitles.count; ++i) {
        [actions addObject:[UIAction actionWithTitle:stageTitles[i] image:nil identifier:nil
                                            handler:^(__unused UIAction *action) {
            [weakSelf runStage:(TCProbeStage)i];
        }]];
    }
    _run.menu = [UIMenu menuWithChildren:actions];
    _run.showsMenuAsPrimaryAction = YES;

    _copy = [UIButton buttonWithType:UIButtonTypeSystem];
    [_copy setTitle:@"Copy log" forState:UIControlStateNormal];
    [_copy addTarget:self action:@selector(copyLog) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[_run, _copy]];
    buttons.distribution = UIStackViewDistributionFillEqually;
    [buttons.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;

    UIStackView *layout = [[UIStackView alloc] initWithArrangedSubviews:@[title, buttons, _status, _log]];
    layout.axis = UILayoutConstraintAxisVertical;
    layout.spacing = 8;
    layout.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:layout];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [layout.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12],
        [layout.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12],
        [layout.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [layout.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
    ]];

    _history = [[TCProbeJournal alloc] initWithContents:nil].contents;
    _run.enabled = _history != nil;
    _status.text = _run.enabled ? @"Choose a stage. An unfinished START entry shows where a run stopped."
                                : @"The saved log could not be read. Testing is disabled.";
    [self showHistory];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self scrollToLatestEntry];
}

- (void)showHistory {
    _copy.enabled = _history.length > 0;
    _log.text = _copy.enabled ? _history : @"No recorded stages yet.";
    [self scrollToLatestEntry];
}

- (void)scrollToLatestEntry {
    if (_log.text.length > 0) {
        [_log scrollRangeToVisible:NSMakeRange(_log.text.length - 1, 1)];
    }
}

- (void)copyLog {
    UIPasteboard.generalPasteboard.string = _history;
}

- (void)runStage:(TCProbeStage)stage {
    if (!_run.enabled) return;
    _run.enabled = NO;
    NSString *title = [NSString stringWithUTF8String:tc_vixl_stage_title(stage)];
    _status.text = [NSString stringWithFormat:@"Running %@…", title];

    NSString *history = _history;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        TCProbeJournal *journal = [[TCProbeJournal alloc] initWithContents:history];
        NSString *attempt = [NSUUID.UUID.UUIDString substringToIndex:8];
        NSString *build = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleVersion"];
        BOOL saved = [journal append:[NSString stringWithFormat:@"START %@ · %@ · build %@", attempt, title, build]];
        NSString *result = @"Could not save the log. Stage result may be incomplete.";
        if (saved) {
            double seconds = 0;
            const char *failure = tc_vixl_run_stage(stage, TCPersistCheckpoint, (__bridge void *)journal, &seconds);
            NSString *summary = failure ? [NSString stringWithFormat:@"FAIL · %s", failure] : @"PASS";
            if (!failure && (stage == TCProbeBenchmark || stage == TCProbeWorkloadBenchmark)) {
                summary = [NSString stringWithFormat:@"PASS · %.6f s", seconds];
            }
            if ([journal append:[NSString stringWithFormat:@"END %@ · %@ · %@", attempt, title, summary]]) {
                result = summary;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_history = journal.contents;
            self->_status.text = result;
            self->_run.enabled = YES;
            [self showHistory];
        });
    });
}
@end

@interface TCProbeSceneDelegate : UIResponder <UIWindowSceneDelegate>
@property(nonatomic, strong) UIWindow *window;
@end

@implementation TCProbeSceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [TCProbeViewController new];
    [self.window makeKeyAndVisible];
}
@end

@interface TCProbeDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation TCProbeDelegate
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(TCProbeDelegate.class));
    }
}
