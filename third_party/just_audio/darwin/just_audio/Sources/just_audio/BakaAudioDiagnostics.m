#import "./include/just_audio/BakaAudioDiagnostics.h"
#import <CoreMedia/CoreMedia.h>
#include <TargetConditionals.h>
#include <math.h>

@implementation BakaAudioDiagnostics {
    AVPlayerItem *_item;
    AVAssetTrack *_track;
    NSDictionary *_input;
    NSDictionary *_failure;
    NSString *_sourceKind;
    BOOL _loading;
    NSUInteger _generation;
}

- (void)reset {
    _generation++;
    _item = nil;
    _track = nil;
    _input = nil;
    _failure = nil;
    _sourceKind = nil;
    _loading = NO;
}

- (void)recordError:(NSError *)error {
    NSMutableArray *causes = [NSMutableArray array];
    // Never return NSError descriptions/userInfo: they can contain signed URLs,
    // headers, credentials or file paths. Codes/domains suffice for triage.
    for (NSUInteger depth = 0; error && depth < 8; depth++) {
        [causes addObject:@{@"domain": error.domain ?: @"", @"code": @(error.code)}];
        id next = error.userInfo[NSUnderlyingErrorKey];
        error = [next isKindOfClass:[NSError class]] ? next : nil;
    }
    _failure = causes.count ? @{@"causes": causes} : nil;
}

+ (NSString *)fourCC:(FourCharCode)value {
    char bytes[] = {(char)(value >> 24), (char)(value >> 16), (char)(value >> 8), (char)value};
    for (NSUInteger i = 0; i < 4; i++) {
        if ((unsigned char)bytes[i] < 32 || (unsigned char)bytes[i] > 126) return nil;
    }
    return [[NSString alloc] initWithBytes:bytes length:4 encoding:NSASCIIStringEncoding];
}

+ (NSDictionary *)formatFacts:(NSArray *)descriptions {
    if (descriptions.count != 1) return @{}; // Multiple sample formats are ambiguous.
    CMFormatDescriptionRef description = (__bridge CMFormatDescriptionRef)descriptions.firstObject;
    if (CMFormatDescriptionGetMediaType(description) != kCMMediaType_Audio) return @{};
    const AudioStreamBasicDescription *asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description);
    if (!asbd) return @{};
    NSMutableDictionary *facts = [NSMutableDictionary dictionary];
    NSString *codec = [self fourCC:asbd->mFormatID];
    NSDictionary *mimes = @{@"aac ": @"audio/mp4a-latm", @"aach": @"audio/mp4a-latm",
        @"aacp": @"audio/mp4a-latm", @".mp3": @"audio/mpeg", @"alac": @"audio/alac",
        @"fLaC": @"audio/flac", @"flac": @"audio/flac", @"lpcm": @"audio/raw", @"ac-3": @"audio/ac3",
        @"ec-3": @"audio/eac3", @"ac-4": @"audio/ac4", @"opus": @"audio/opus"};
    if (codec) facts[@"inputCodec"] = codec;
    if (codec && mimes[codec]) facts[@"inputMime"] = mimes[codec];
    if (isfinite(asbd->mSampleRate) && asbd->mSampleRate > 0) facts[@"inputSampleRate"] = @(asbd->mSampleRate);
    if (asbd->mChannelsPerFrame > 0) facts[@"inputChannels"] = @(asbd->mChannelsPerFrame);
    // A decoder's float sample size is not the encoded bit depth of AAC/AC-4.
    if ((asbd->mFormatID == kAudioFormatLinearPCM || [codec isEqualToString:@"alac"] ||
         [codec isEqualToString:@"fLaC"] || [codec isEqualToString:@"flac"]) && asbd->mBitsPerChannel > 0) {
        facts[@"inputBits"] = @(asbd->mBitsPerChannel);
    }
    if (asbd->mFormatID == kAudioFormatLinearPCM) {
        facts[@"inputPcmEncoding"] = (asbd->mFormatFlags & kAudioFormatFlagIsFloat) ? @"float" : @"integer";
    }
    return facts;
}

- (void)observeInput:(AVQueuePlayer *)player {
    AVPlayerItem *item = player.currentItem;
    AVAssetTrack *track = nil;
    NSUInteger count = 0;
    if (item.status == AVPlayerItemStatusReadyToPlay) {
        // Item tracks are the enabled tracks in the current player item, rather
        // than the first audio track in the asset (which may be unselected).
        for (AVPlayerItemTrack *candidate in item.tracks) {
            if (candidate.enabled && [candidate.assetTrack.mediaType isEqualToString:AVMediaTypeAudio]) {
                track = candidate.assetTrack;
                count++;
            }
        }
    }
    if (count != 1) track = nil;
    if (_item != item || _track != track) {
        if (item && _item != item) {
            _failure = nil;
            _sourceKind = nil;
        }
        _generation++;
        _item = item;
        _track = track;
        _input = nil;
        _loading = NO;
    }
    if (!track || _loading) return;
    // A streaming asset can change formats without replacing its item/track.
    // Reading already-loaded descriptions does not initiate synchronous I/O.
    if ([track statusOfValueForKey:@"formatDescriptions" error:nil] == AVKeyValueStatusLoaded) {
        _input = [BakaAudioDiagnostics formatFacts:track.formatDescriptions];
        return;
    }
    _input = nil;
    _loading = YES;
    NSUInteger generation = _generation;
    __weak BakaAudioDiagnostics *weakSelf = self;
    __weak AVQueuePlayer *weakPlayer = player;
    [track loadValuesAsynchronouslyForKeys:@[@"formatDescriptions"] completionHandler:^{
        dispatch_async(dispatch_get_main_queue(), ^{
            BakaAudioDiagnostics *owner = weakSelf;
            if (!owner || generation != owner->_generation || weakPlayer.currentItem != item) return;
            owner->_loading = NO;
            if ([track statusOfValueForKey:@"formatDescriptions" error:nil] == AVKeyValueStatusLoaded) {
                owner->_input = [BakaAudioDiagnostics formatFacts:track.formatDescriptions];
            }
            // No cancelLoading: this asset also belongs to actual playback.
        });
    }];
}

- (NSDictionary *)snapshot:(AVQueuePlayer *)player {
    [self observeInput:player];
    AVPlayerItem *item = player.currentItem;
    BOOL ready = item && item.status == AVPlayerItemStatusReadyToPlay;
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:@{
        @"backend": @"AVPlayer", @"playerInitialized": @(player != nil),
        @"playerStatus": player ? @(player.status) : @(-1),
        @"itemStatus": item ? @(item.status) : @(-1), @"itemReady": @(ready),
        @"playing": @(player && player.rate > 0), @"outputVerified": @NO,
        @"spatialOutput": @"unverified"}];
    if (ready && _input) [result addEntriesFromDictionary:_input];
    if (@available(macOS 10.12, iOS 10.0, *)) {
        result[@"buffering"] = @(player.timeControlStatus == AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate);
    }
    if ([item.asset isKindOfClass:[AVURLAsset class]]) {
        NSURL *url = ((AVURLAsset *)item.asset).URL;
        _sourceKind = url.isFileURL ? @"file" :
            ([@[@"127.0.0.1", @"localhost", @"::1"] containsObject:url.host.lowercaseString ?: @""] ? @"loopback" : @"remote");
    }
    if (_sourceKind) result[@"sourceKind"] = _sourceKind;
    double seconds = player ? CMTimeGetSeconds(player.currentTime) : NAN;
    if (player && isfinite(seconds) && seconds >= 0 && seconds < 1e12) result[@"positionUs"] = @((int64_t)(seconds * 1e6));
    if (item.error || player.error) [self recordError:item.error ?: player.error];
    if (_failure) result[@"failure"] = _failure;
#if !TARGET_OS_OSX
    result[@"platform"] = @"ios";
    result[@"outputScope"] = @"audio-session";
    AVAudioSession *session = AVAudioSession.sharedInstance;
    NSMutableArray *ports = [NSMutableArray array];
    for (AVAudioSessionPortDescription *port in session.currentRoute.outputs) {
        if (![ports containsObject:port.portType]) [ports addObject:port.portType];
    }
    // Port types only, never device names, UIDs or Bluetooth addresses.
    result[@"outputPortTypes"] = ports;
    if (ports.count > 0) {
        if (session.outputNumberOfChannels > 0) result[@"sessionOutputChannels"] = @(session.outputNumberOfChannels);
        if (isfinite(session.sampleRate) && session.sampleRate > 0) result[@"sessionOutputSampleRate"] = @(session.sampleRate);
        if (isfinite(session.outputLatency) && session.outputLatency >= 0) result[@"sessionOutputLatencyMs"] = @(session.outputLatency * 1000);
    }
#else
    result[@"platform"] = @"macos";
#endif
    return result;
}
@end
