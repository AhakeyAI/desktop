#import "AhaKeyAudioTapGuard.h"

BOOL AhaKeyInstallAudioTap(AVAudioInputNode *input,
                           AVAudioFormat *format,
                           AVAudioNodeTapBlock tapBlock,
                           NSError **error) {
    @try {
        [input installTapOnBus:0 bufferSize:1024 format:format block:tapBlock];
        return YES;
    } @catch (NSException *exception) {
        if (error) {
            NSString *reason = exception.reason ?: @"输入设备暂不可用";
            *error = [NSError errorWithDomain:@"labs.aha.ahakeyconfig.audio-tap"
                                         code:1
                                     userInfo:@{
                NSLocalizedDescriptionKey: [NSString stringWithFormat:@"无法启动麦克风：%@", reason]
            }];
        }
        return NO;
    }
}
