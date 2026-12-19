#import <AVFoundation/AVFoundation.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

BOOL AhaKeyInstallAudioTap(AVAudioInputNode *input,
                           AVAudioFormat *format,
                           AVAudioNodeTapBlock tapBlock,
                           NSError * _Nullable * _Nullable error);

NS_ASSUME_NONNULL_END
