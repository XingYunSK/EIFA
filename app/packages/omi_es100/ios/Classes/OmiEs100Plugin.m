#import "OmiEs100Plugin.h"
#import <TargetConditionals.h>
#if !TARGET_OS_SIMULATOR
#import <UTEBluetoothRYApi/UTEBluetoothMgr.h>

@interface OmiEs100Plugin () <UTEBluetoothDelegate>
@property(nonatomic,strong) FlutterMethodChannel *channel;
@property(nonatomic) BOOL initialized;
@property(nonatomic,copy) FlutterResult pendingRead;
@property(nonatomic) NSUInteger readGeneration;
@property(nonatomic) BOOL scanRequested;
@property(nonatomic,copy) NSString *scanTarget;
@property(nonatomic,copy) NSString *connectedIdentifier;
@property(nonatomic,copy) FlutterResult pendingConnect;
@property(nonatomic,copy) NSString *connectingIdentifier;
@property(nonatomic) NSUInteger connectionAttempt;
@property(nonatomic,copy) NSString *directTarget;
@property(nonatomic,strong) UTEModelDevice *directDevice;
- (void)startDirectConnection;
- (void)startConnectionScan:(NSString *)identifier;
- (void)connectDiscoveredDevice:(UTEModelDevice *)model;
- (void)reportConnectionStatus:(UTEDevicesStatus)status error:(NSError *)error;
@end
#endif

@implementation OmiEs100Plugin
+ (void)registerWithRegistrar:(NSObject<FlutterPluginRegistrar> *)registrar {
    FlutterMethodChannel *channel = [FlutterMethodChannel methodChannelWithName:@"com.omi/es100"
                                                               binaryMessenger:registrar.messenger];
    OmiEs100Plugin *plugin = [OmiEs100Plugin new];
#if !TARGET_OS_SIMULATOR
    plugin.channel = channel;
#endif
    [registrar addMethodCallDelegate:plugin channel:channel];
}

#if !TARGET_OS_SIMULATOR
- (void)emit:(NSString *)name data:(NSDictionary *)data {
    dispatch_async(dispatch_get_main_queue(), ^{ [self.channel invokeMethod:name arguments:data]; });
}
- (void)uteBluetoothStatus:(UTEBluetoothStatus)status {
    NSLog(@"[ES100] SDK Bluetooth status=%ld", (long)status);
    [self emit:@"bluetooth" data:@{@"status":@(status)}];
    if (status != UTEBluetoothStatusOpen) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.directTarget) [self startDirectConnection];
        else if (self.scanRequested || self.scanTarget) [self discover];
    });
}
- (void)discover {
    UTEBluetoothMgr *ble = [UTEBluetoothMgr sharedInstance];
    if (!ble.isOpenBluetooth || ble.isScanning) return;
    NSLog(@"[ES100] Starting SDK discovery");
    [ble startScanDevices];
}
static NSString *es100HardwareAddress(UTEModelDevice *model) {
    if (!model) return @"";
    if (model.addressStr.length) return model.addressStr;
    if (model.advertisementAddress.length) return model.advertisementAddress;
    if (model.element.address.length) return model.element.address;
    return @"";
}

- (void)uteDiscoverDevices:(UTEModelDevice *)model {
    // The SDK already filters for ES100. Advertisement service UUIDs are optional.
    if (!model.identifier.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.scanRequested) {
            NSLog(@"[ES100] SDK discovered a band, advertised services=%lu", (unsigned long)model.mServicesUUID.count);
            [self emit:@"discovered" data:@{
                @"id":model.identifier,
                @"name":model.name ?: @"",
                @"rssi":@(model.rssi),
                @"address":es100HardwareAddress(model),
            }];
        }
        if ([self.scanTarget isEqualToString:model.identifier]) [self connectDiscoveredDevice:model];
    });
}
- (void)finishConnect:(FlutterError *)error {
    FlutterResult completion = self.pendingConnect;
    self.pendingConnect = nil;
    self.directTarget = nil;
    self.directDevice = nil;
    self.scanTarget = nil;
    self.connectingIdentifier = nil;
    if (completion) completion(error);
}
- (void)startConnectionScan:(NSString *)identifier {
    self.scanTarget = identifier;
    NSUInteger attempt = ++self.connectionAttempt;
    NSLog(@"[ES100] Scanning for the target device");
    [self discover];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 8 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.connectionAttempt != attempt || !self.scanTarget) return;
        if (!self.scanRequested) [[UTEBluetoothMgr sharedInstance] stopScanDevices];
        NSLog(@"[ES100] Reconnect scan did not find a fresh advertisement");
        [self finishConnect:[FlutterError errorWithCode:@"device_not_seen" message:nil details:nil]];
    });
}
- (void)startDirectConnection {
    NSString *identifier = self.directTarget;
    if (!identifier) return;
    self.directTarget = nil;
    UTEModelDevice *model = [UTEModelDevice new];
    model.identifier = identifier;
    self.directDevice = model;
    self.connectingIdentifier = identifier;
    NSLog(@"[ES100] Automatic reconnect by saved identifier");
    [[UTEBluetoothMgr sharedInstance] connectDevice:model];
}
- (void)connectDiscoveredDevice:(UTEModelDevice *)model {
    UTEBluetoothMgr *ble = [UTEBluetoothMgr sharedInstance];
    self.connectingIdentifier = self.scanTarget;
    self.scanTarget = nil;
    self.scanRequested = NO;
    [ble stopScanDevices];
    NSUInteger attempt = self.connectionAttempt;
    [self emit:@"connection" data:@{@"status":@(UTEDevicesStatusConnecting), @"connected":@NO, @"id":model.identifier}];
    // Let discovery stop before asking the vendor SDK to connect.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        if (self.connectionAttempt != attempt || !self.connectingIdentifier) return;
        NSLog(@"[ES100] Connecting with fresh advertisement, services=%@", model.mServicesUUID);
        [ble connectDevice:model];
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.connectionAttempt != attempt || !self.connectingIdentifier) return;
        [self reportConnectionStatus:UTEDevicesStatusConnectionTimedout error:nil];
        [ble disconnectDevices:model];
    });
}
- (void)uteDevicesStatus:(UTEDevicesStatus)status error:(NSError *)error userInfo:(NSDictionary *)info {
    dispatch_async(dispatch_get_main_queue(), ^{ [self reportConnectionStatus:status error:error]; });
}
- (void)reportConnectionStatus:(UTEDevicesStatus)status error:(NSError *)error {
    UTEModelDevice *model = [UTEBluetoothMgr sharedInstance].connnectModel;
    NSMutableDictionary *event = [@{@"status":@(status), @"connected":@(status == UTEDevicesStatusConnected)} mutableCopy];
    if (error) {
        event[@"error"] = error.localizedDescription;
        event[@"errorCode"] = @(error.code);
    }
    NSLog(@"[ES100] SDK connection status=%ld errorDomain=%@ errorCode=%ld",
          (long)status, error.domain ?: @"none", (long)error.code);
    NSString *targetIdentifier = self.connectingIdentifier;
    NSString *identifier = status == UTEDevicesStatusConnected ? model.identifier : (targetIdentifier ?: model.identifier ?: self.connectedIdentifier);
    if (status == UTEDevicesStatusConnected) self.connectedIdentifier = identifier;
    if (status == UTEDevicesStatusDisconnected) self.connectedIdentifier = nil;
    if (identifier) event[@"id"] = identifier;
    if (status == UTEDevicesStatusConnected && identifier) {
        [[UTEDeviceMgr sharedInstance].recordMgr onNotifyStartRecordBlock:^(NSInteger code, UTEModelRecordInfo *info) {
            if (code == UTEDeviceErrorNil && info && info.reslut == UTERecordingResultSuccess) {
                [self emit:@"recording" data:@{@"id":identifier, @"active":@YES, @"session":@(info.sessionID)}];
            }
        }];
        [[UTEDeviceMgr sharedInstance].recordMgr onNotifyStopRecordBlock:^(NSInteger code, UTEModelRecordStopInfo *info) {
            if (code == UTEDeviceErrorNil && info) {
                [self emit:@"recording" data:@{@"id":identifier, @"active":@NO, @"session":@(info.sessionID), @"saved":@(info.file_exist == 1)}];
            }
        }];
        event[@"firmware"] = model.version ?: @"";
        event[@"recording"] = @(model.hasAIRecording);
        event[@"address"] = es100HardwareAddress(model);
    }
    [self emit:@"connection" data:event];
    if (self.directDevice && status != UTEDevicesStatusConnected &&
        status != UTEDevicesStatusConnecting && status != UTEDevicesStatusDisconnecting) {
        self.directDevice = nil;
        self.connectingIdentifier = nil;
        [self startConnectionScan:targetIdentifier];
        return;
    }
    if (targetIdentifier && status != UTEDevicesStatusConnecting && status != UTEDevicesStatusDisconnecting) {
        BOOL connected = status == UTEDevicesStatusConnected && [identifier isEqualToString:targetIdentifier];
        [self finishConnect:connected ? nil : [FlutterError
            errorWithCode:status == UTEDevicesStatusConnectionTimedout ? @"connection_timeout" : @"es100_connect_failed"
            message:error.localizedDescription details:@(status)]];
    }
}
- (void)finishRead:(id)value generation:(NSUInteger)generation {
    if (generation != self.readGeneration || !self.pendingRead) return;
    FlutterResult completion = self.pendingRead;
    self.pendingRead = nil;
    completion(value);
}
- (void)readRange:(NSDictionary *)args record:(UTERecordMgr *)record result:(FlutterResult)result {
    NSInteger session = [args[@"session"] integerValue];
    NSInteger start = [args[@"start"] integerValue];
    NSInteger end = [args[@"end"] integerValue];
    if (self.pendingRead || session <= 0 || start < 0 || end <= start || end - start > 65536) {
        result([FlutterError errorWithCode:@"invalid_range_or_busy" message:@"Invalid or concurrent recording read" details:nil]);
        return;
    }
    self.pendingRead = result;
    NSUInteger generation = ++self.readGeneration;
    NSUInteger expected = (NSUInteger)(end - start);
    NSMutableData *fragments = [NSMutableData dataWithCapacity:expected];
    __block BOOL fragmentsOverflowed = NO;
    __block NSData *completeData = nil;
    __weak OmiEs100Plugin *weakSelf = self;
    [record onNotifySyncRecordDataBlock:^(BOOL completed, NSInteger sid, NSInteger size, NSData *part, NSData *whole) {
        if (sid != session) {
            if (completed) NSLog(@"[ES100] Audio callback session mismatch expected=%ld received=%ld bytes=%lu",
                                 (long)session, (long)sid, (unsigned long)whole.length);
            return;
        }
        NSData *payload = [(completed ? whole : part) copy];
        dispatch_async(dispatch_get_main_queue(), ^{
            OmiEs100Plugin *plugin = weakSelf;
            if (!plugin.pendingRead || generation != plugin.readGeneration) return;
            if (completed) {
                completeData = payload;
            } else if (!fragmentsOverflowed && payload.length <= expected - fragments.length) {
                if (payload.length) [fragments appendData:payload];
            } else {
                fragmentsOverflowed = YES;
            }
        });
    }];
    [record onNotifySyncRecordDataCompleteBlock:^(NSInteger sid) {
        if (sid != session) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            OmiEs100Plugin *plugin = weakSelf;
            if (!plugin.pendingRead || generation != plugin.readGeneration) return;
            // The SDK exposes both data blocks and a separate transfer-complete notification.
            NSData *audio = completeData;
            if (audio.length == 0 && !fragmentsOverflowed && fragments.length == expected) audio = [fragments copy];
            if (audio.length == expected) {
                NSLog(@"[ES100] Recording range received session=%ld start=%ld bytes=%lu",
                      (long)session, (long)start, (unsigned long)audio.length);
                [plugin finishRead:[FlutterStandardTypedData typedDataWithBytes:audio] generation:generation];
            } else {
                NSLog(@"[ES100] Incomplete recording range session=%ld start=%ld expected=%lu full=%lu fragments=%lu overflow=%d",
                      (long)session, (long)start, (unsigned long)expected, (unsigned long)completeData.length,
                      (unsigned long)fragments.length, fragmentsOverflowed);
                [plugin finishRead:[FlutterError errorWithCode:@"short_read" message:@"ES100 returned an incomplete range"
                                                    details:@{@"expected":@(expected), @"full":@(completeData.length),
                                                              @"fragments":@(fragments.length)}] generation:generation];
            }
        });
    }];
    [record syncRecordData:session startIndex:start endIndex:end fileType:[args[@"type"] integerValue]
                     Block:^(NSInteger code, NSInteger sid, NSInteger status) {
        if (code == UTEDeviceErrorNil && status == 0 && sid == session) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishRead:[FlutterError errorWithCode:@"read_failed" message:@"ES100 refused recording transfer"
                                               details:@{@"code":@(code), @"status":@(status)}] generation:generation];
        });
    }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self.readGeneration == generation && self.pendingRead) {
            [record stopSyncRecordDataBlock:^(NSInteger code) {}];
            [self finishRead:[FlutterError errorWithCode:@"timeout" message:@"ES100 transfer timed out" details:nil]
                  generation:generation];
        }
    });
}
static void complete(FlutterResult result, NSInteger code, id value) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (code == UTEDeviceErrorNil) result(value);
        else if (code == UTEDeviceErrorNotSupport) {
            result([FlutterError errorWithCode:@"unsupported" message:@"ES100 firmware does not support this command" details:@(code)]);
        }
        else result([FlutterError errorWithCode:@"ute" message:@"ES100 SDK error" details:@(code)]);
    });
}

static void completeDeviceCommand(FlutterResult result, NSString *command, NSInteger code, id value) {
    NSLog(@"[ES100] %@ SDK code=%ld", command, (long)code);
    complete(result, code, value);
}

+ (NSString *)wipeBlockedMessageForResult:(NSInteger)deleteResult {
    switch (deleteResult) {
        case 1: return @"手环正在录音中，请先停止录音后再清空";
        case 2: return @"手环中有已收藏的录音，无法在 App 端直接清空";
        case 3: return @"手环正在播放录音，请先停止播放后再清空";
        case 4: return @"手环处于 USB 模式，请断开连接后重试";
        default: return @"手环暂不允许清空录音，请稍后重试";
    }
}

- (void)deleteRecordFiles:(NSArray<NSDictionary<NSString *, NSNumber *> *> *)files
                  atIndex:(NSUInteger)index
                  deleted:(NSInteger)deleted
                   record:(UTERecordMgr *)record
                   result:(FlutterResult)result {
    if (index >= files.count) {
        dispatch_async(dispatch_get_main_queue(), ^{
            result(@{@"deleted":@(deleted), @"total":@(files.count)});
        });
        return;
    }
    NSDictionary<NSString *, NSNumber *> *file = files[index];
    NSInteger fileName = [file[@"fileName"] integerValue];
    UTERecordingFileType fileType = (UTERecordingFileType)[file[@"type"] integerValue];
    [record deletelRecordFile:fileName fileType:fileType Block:^(NSInteger code, NSInteger sessionId, NSInteger deleteResult) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (code != UTEDeviceErrorNil) {
                completeDeviceCommand(result, @"deletelRecordFile", code, nil);
                return;
            }
            if (deleteResult != 0) {
                result([FlutterError errorWithCode:@"wipe_blocked"
                                           message:[OmiEs100Plugin wipeBlockedMessageForResult:deleteResult]
                                           details:@{@"result":@(deleteResult), @"session":@(sessionId),
                                                     @"deleted":@(deleted), @"total":@(files.count)}]);
                return;
            }
            NSLog(@"[ES100] Wiped recording session=%ld (%lu/%lu)",
                  (long)sessionId, (unsigned long)(index + 1), (unsigned long)files.count);
            [self deleteRecordFiles:files atIndex:index + 1 deleted:deleted + 1 record:record result:result];
        });
    }];
}

- (void)wipeRecordingsForRecordMgr:(UTERecordMgr *)record result:(FlutterResult)result {
    void (^startListing)(void) = ^{
        [record getRecordFileList:0 StartSession:0 OnlyOne:0 Block:^(NSInteger code, UTEModelRecordFileListInfo *model) {
            // UTEModelRecordFileListInfo.fileArray is declared `assign` in the vendor SDK, so copy
            // its entries synchronously inside the callback before dispatching to the main queue.
            BOOL hasModel = (model != nil);
            NSInteger expectedCount = model ? model.count : 0;
            NSMutableArray<NSDictionary<NSString *, NSNumber *> *> *snapshot = [NSMutableArray array];
            if (code == UTEDeviceErrorNil && model) {
                for (UTEModelRecordFileInfo *file in model.fileArray) {
                    [snapshot addObject:@{@"fileName": @(file.fileName), @"type": @(file.type)}];
                }
            }
            NSArray<NSDictionary<NSString *, NSNumber *> *> *files = [snapshot copy];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (code == UTEDeviceErrorDataEmpty || code == UTEDeviceErrorFileEmpty) {
                    result(@{@"deleted":@0, @"total":@0});
                    return;
                }
                if (code != UTEDeviceErrorNil) {
                    completeDeviceCommand(result, @"getRecordFileList", code, nil);
                    return;
                }
                if (!hasModel || (expectedCount > 0 && !files.count)) {
                    result([FlutterError errorWithCode:@"invalid_directory"
                                               message:@"ES100 returned no directory data"
                                               details:nil]);
                    return;
                }
                if (!files.count) {
                    result(@{@"deleted":@0, @"total":@0});
                    return;
                }
                [self deleteRecordFiles:files atIndex:0 deleted:0 record:record result:result];
            });
        }];
    };

    [record getRecordStatusBlock:^(NSInteger code, UTEModelRecordStatus *info) {
        BOOL hasInfo = (info != nil);
        UTERecordStateType state = info ? info.state : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (code == UTEDeviceErrorNil && hasInfo) {
                if (state == UTERecordStateTypeRecording) {
                    result([FlutterError errorWithCode:@"wipe_blocked"
                                               message:@"手环正在录音中，请先停止录音后再清空"
                                               details:@{@"state":@(state)}]);
                    return;
                }
                if (state == UTERecordStateTypePlaying) {
                    result([FlutterError errorWithCode:@"wipe_blocked"
                                               message:@"手环正在播放录音，请先停止播放后再清空"
                                               details:@{@"state":@(state)}]);
                    return;
                }
                if (state == UTERecordStateTypeUSBConnected) {
                    result([FlutterError errorWithCode:@"wipe_blocked"
                                               message:@"手环处于 USB 模式，请断开连接后重试"
                                               details:@{@"state":@(state)}]);
                    return;
                }
            }
            if (code != UTEDeviceErrorNil && code != UTEDeviceErrorNotSupport) {
                completeDeviceCommand(result, @"getRecordStatusBlock", code, nil);
                return;
            }
            startListing();
        });
    }];
}
#endif

- (void)handleMethodCall:(FlutterMethodCall *)call result:(FlutterResult)result {
#if TARGET_OS_SIMULATOR
    result([FlutterError errorWithCode:@"physical_device_required" message:@"ES100 requires an iPhone" details:nil]);
#else
    UTEBluetoothMgr *ble = [UTEBluetoothMgr sharedInstance];
    NSString *method = call.method;
    if (([method isEqualToString:@"scan"] || [method isEqualToString:@"connect"]) && !self.initialized) {
        ble.delegate = self;
        ble.filterName = @"ES100";
        self.initialized = YES;
        [ble initUTEMgr];
    }
    if ([method isEqualToString:@"scan"]) {
        self.scanRequested = YES;
        if (!self.connectingIdentifier) [self discover];
        result(nil);
        return;
    }
    if ([method isEqualToString:@"stopScan"]) {
        self.scanRequested = NO;
        if (!self.scanTarget) [ble stopScanDevices];
        result(nil);
        return;
    }
    if ([method isEqualToString:@"connect"]) {
        NSString *identifier = call.arguments[@"id"];
        if (!identifier.length || self.pendingConnect) {
            result([FlutterError errorWithCode:@"connect_unavailable" message:nil details:nil]);
            return;
        }
        self.pendingConnect = result;
        if (![call.arguments[@"reconnect"] boolValue]) {
            [self startConnectionScan:identifier];
            return;
        }
        self.directTarget = identifier;
        NSUInteger attempt = ++self.connectionAttempt;
        if (ble.isOpenBluetooth) [self startDirectConnection];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 12 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            if (self.connectionAttempt != attempt || (!self.directTarget && !self.directDevice)) return;
            UTEModelDevice *model = self.directDevice;
            self.directTarget = nil;
            self.directDevice = nil;
            self.connectingIdentifier = nil;
            if (model) [ble disconnectDevices:model];
            [self startConnectionScan:identifier];
        });
        return;
    }
    UTEModelDevice *device = ble.connnectModel;
    if ([method isEqualToString:@"disconnect"]) {
        // Unpairing: stop any pending connection so a reconnect cannot revive the link.
        ++self.connectionAttempt;
        self.scanTarget = nil;
        self.directTarget = nil;
        self.directDevice = nil;
        self.connectingIdentifier = nil;
        if (self.pendingConnect) {
            FlutterResult completion = self.pendingConnect;
            self.pendingConnect = nil;
            completion([FlutterError errorWithCode:@"cancelled" message:nil details:nil]);
        }
        if (!self.scanRequested && self.initialized) [ble stopScanDevices];
        NSString *identifier = call.arguments[@"id"];
        if (device && (!identifier.length || [device.identifier isEqualToString:identifier])) {
            [ble disconnectDevices:device];
        }
        result(nil);
        return;
    }
    if ([method isEqualToString:@"current"]) {
        BOOL connected = device && ble.connectStatus == UTEDevicesStatusConnected;
        result(connected ? @{@"connected":@YES, @"id":device.identifier,
                             @"name":device.name ?: @"", @"recording":@(device.hasAIRecording),
                             @"firmware":device.version ?: @"",
                             @"address":es100HardwareAddress(device)} : @{@"connected":@NO});
        return;
    }
    if (!device || ble.connectStatus != UTEDevicesStatusConnected) {
        result([FlutterError errorWithCode:@"disconnected" message:@"ES100 disconnected" details:nil]);
        return;
    }
    UTEDeviceMgr *manager = ble.mgrDevice;
    UTERecordMgr *record = manager.recordMgr;
    if ([method isEqualToString:@"range"] || [method isEqualToString:@"files"] ||
        [method isEqualToString:@"wipeRecordings"] ||
        [method isEqualToString:@"battery"] ||
        [method isEqualToString:@"status"] || [method isEqualToString:@"start"] || [method isEqualToString:@"stop"] ||
        [method isEqualToString:@"storage"] ||
        [method isEqualToString:@"healthFrameCount"] || [method isEqualToString:@"healthFrame"] ||
        [method isEqualToString:@"healthStress"] || [method isEqualToString:@"healthSleep"] ||
        [method isEqualToString:@"healthActivity"] || [method isEqualToString:@"incomingCalls"] ||
        [method isEqualToString:@"notificationTypes"] || [method isEqualToString:@"alarms"] ||
        [method isEqualToString:@"doNotDisturb"] ||
        [method isEqualToString:@"screenDuration"] ||
        [method isEqualToString:@"screenDurationOptions"] ||
        [method isEqualToString:@"setScreenDuration"]) {
        if (![device.identifier isEqualToString:call.arguments[@"id"]]) {
            result([FlutterError errorWithCode:@"device_changed" message:@"ES100 connection changed" details:nil]);
            return;
        }
    }
    if ([method isEqualToString:@"healthActivity"]) {
        [manager getCurrentDayTotalWorkoutData:^(UTEModelTodayStep *model, NSInteger code, NSDictionary *info) {
            UTEModelTodayHRM *sample = model.lastHeartRate;
            completeDeviceCommand(result, @"getCurrentDayTotalWorkoutData",
                                  code == UTEDeviceErrorDataEmpty ? UTEDeviceErrorNil : code,
                                  model ? @{@"calories":@(model.totalCalorie),
                                            @"heart":@(sample.rate), @"timestamp":@(sample.lastTime)} : nil);
        }];
    } else if ([method isEqualToString:@"healthFrameCount"] || [method isEqualToString:@"healthFrame"] ||
               [method isEqualToString:@"healthStress"] || [method isEqualToString:@"healthSleep"]) {
        NSInteger start = [call.arguments[@"start"] integerValue];
        NSInteger end = [call.arguments[@"end"] integerValue];
        if (start <= 0 || end <= start || end - start > 8 * 86400) {
            result([FlutterError errorWithCode:@"invalid_health_window" message:nil details:nil]);
            return;
        }
        if ([method isEqualToString:@"healthFrameCount"]) {
            BOOL expanded = device.hasHealthExpansion;
            void (^completed)(NSInteger, NSInteger, NSDictionary *) = ^(NSInteger count, NSInteger code, NSDictionary *info) {
                NSLog(@"[ES100] healthFrameCount rawCount=%ld expanded=%d code=%ld", (long)count, expanded, (long)code);
                if (code == UTEDeviceErrorDataEmpty) {
                    completeDeviceCommand(result, method, UTEDeviceErrorNil, @0);
                } else {
                    // The expanded protocol reports a count. The legacy SDK documents an inclusive index.
                    completeDeviceCommand(result, method, code, @(expanded ? count : count + 1));
                }
            };
            if (expanded) [manager getSampleFrameListNew:start endTime:end block:completed];
            else [manager getSampleFrameList:start endTime:end block:completed];
        } else if ([method isEqualToString:@"healthFrame"]) {
            NSInteger index = [call.arguments[@"index"] integerValue];
            __block BOOL finished = NO;
            void (^finish)(NSInteger, NSArray *) = ^(NSInteger code, NSArray *samples) {
                if (finished) return;
                finished = YES;
                completeDeviceCommand(result, method, code, samples);
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 9 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                if (finished) return;
                NSLog(@"[ES100] healthFrame index=%ld timed out", (long)index);
                finish(UTEDeviceErrorCmdTimeout, nil);
            });
            [manager getSampleDetailData:start endTime:end index:index block:^(UTEModelMotionFrame *frame, NSInteger code, NSDictionary *info) {
                if (code != UTEDeviceErrorNil) {
                    dispatch_async(dispatch_get_main_queue(), ^{ finish(code, nil); });
                    return;
                }
                // The SDK can deliver an empty completion before the requested frame arrives.
                if (!frame || frame.index != index || frame.startTime <= 0) return;
                NSMutableArray *samples = [NSMutableArray array];
                for (UTEModelMotionFrameItem *item in frame.frameItemList) {
                    UTEModelMotionFrameItemContent *c = item.content;
                    if (!c || item.offset < 0) continue;
                    NSInteger heart = c.dynamicHeartRate > 0 ? c.dynamicHeartRate : c.restingHeartRate;
                    if (heart <= 0) heart = c.heartRateAve;
                    if (heart <= 0 && c.isSupportHeartRateV3) heart = c.restingHeartRateV3;
                    if (heart <= 0 && c.isSupportHeartRateV2) heart = c.restingHeartRateV2;
                    [samples addObject:@{@"timestamp":@(frame.startTime + item.offset * 60), @"heart":@(heart),
                        @"oxygen":@(c.bloodOxygen), @"systolic":@(c.systolicPressure), @"diastolic":@(c.diastolicPressure),
                        @"mood":@(c.mood), @"hrv":@(c.heartRateVariability), @"steps":@(c.step)}];
                }
                dispatch_async(dispatch_get_main_queue(), ^{ finish(code, samples); });
            }];
        } else if ([method isEqualToString:@"healthStress"]) {
            [manager downloadStressDataFileModel:start endTime:end filePath:nil block:^(CGFloat progress, BOOL success,
                NSInteger code, NSString *file, NSString *uuid, NSArray<UTEModeStressOneData *> *samples) {
                if (!success && code == UTEDeviceErrorNil) return;
                NSMutableArray *rows = [NSMutableArray array];
                for (UTEModeStressOneData *sample in samples) {
                    [rows addObject:@{@"timestamp":@(sample.startTime), @"stress":@(sample.stressValue)}];
                }
                BOOL empty = code == UTEDeviceErrorFileEmpty || code == UTEDeviceErrorDataEmpty;
                completeDeviceCommand(result, method, empty ? UTEDeviceErrorNil : code, rows);
            }];
        } else {
            [manager getSciSleepModelWithStartTime:start endTime:end block:^(NSArray<UTEModelSciSleepFileData *> *debug,
                CGFloat progress, BOOL success, NSInteger code, NSString *file, NSDictionary *info) {
                if (!success && code == UTEDeviceErrorNil) return;
                NSMutableArray *rows = [NSMutableArray array];
                for (NSArray *day in info[kSDKQuerySleepDayByDay]) {
                    for (UTEModelSciSleepFileData *segment in day) {
                        [rows addObject:@{@"timestamp":@(segment.timeStamp), @"minutes":@(segment.sleepTime),
                                           @"type":@(segment.sleepType)}];
                    }
                }
                BOOL empty = code == UTEDeviceErrorFileEmpty || code == UTEDeviceErrorDataEmpty;
                completeDeviceCommand(result, method, empty ? UTEDeviceErrorNil : code, rows);
            }];
        }
    } else if ([method isEqualToString:@"incomingCalls"]) {
        [manager getIncomingEnableBlock:^(BOOL enabled, NSInteger code) {
            completeDeviceCommand(result, @"getIncomingEnableBlock", code, @(enabled));
        }];
    } else if ([method isEqualToString:@"notificationTypes"]) {
        if (!device.hasNewANCS) {
            completeDeviceCommand(result, @"hasNewANCS", UTEDeviceErrorNotSupport, nil);
            return;
        }
        [manager getSupportAPPNoticeBlock:^(NSInteger code, NSArray<UTEModelANCSAPPInfo *> *list) {
            NSMutableDictionary *values = [NSMutableDictionary dictionary];
            for (UTEModelANCSAPPInfo *entry in list) {
                if (entry.enable != 0 && entry.enable != 1) continue;
                if (entry.app == UTEAppSMS) values[@"sms"] = @(entry.enable == 1);
                if (entry.app == UTEAppiOSOther) values[@"other"] = @(entry.enable == 1);
            }
            completeDeviceCommand(result, @"getSupportAPPNoticeBlock", code, values);
        }];
    } else if ([method isEqualToString:@"alarms"]) {
        [manager getAlarmArrayModel:^(NSInteger code, NSArray<UTEModelClock *> *alarms) {
            NSMutableArray *times = [NSMutableArray array];
            for (UTEModelClock *alarm in alarms) {
                if (alarm.enable && alarm.timeHour >= 0 && alarm.timeHour < 24 && alarm.timeMin >= 0 && alarm.timeMin < 60) {
                    [times addObject:@(alarm.timeHour * 60 + alarm.timeMin)];
                }
            }
            completeDeviceCommand(result, @"getAlarmArrayModel", code, alarms ? times : nil);
        }];
    } else if ([method isEqualToString:@"doNotDisturb"]) {
        [manager readDNDInfo:^(UTEModeDNDInfo *info, NSInteger code) {
            NSDictionary *state = nil;
            if (info) {
                state = @{@"allDay":@(info.enableAllDay), @"scheduled":@(info.enableTime),
                          @"start":(id)info.startTime ?: [NSNull null], @"end":(id)info.endTime ?: [NSNull null]};
            }
            completeDeviceCommand(result, @"readDNDInfo", code, state);
        }];
    } else if ([method isEqualToString:@"screenDuration"]) {
        [manager readLightTime:^(NSInteger seconds, NSInteger code) {
            completeDeviceCommand(result, @"readLightTime", code, @(seconds));
        }];
    } else if ([method isEqualToString:@"screenDurationOptions"]) {
        [manager readLightSetTimeList:^(NSArray *options, NSInteger code) {
            NSMutableOrderedSet<NSNumber *> *seconds = [NSMutableOrderedSet orderedSet];
            for (id option in options) {
                if (![option isKindOfClass:[NSString class]] && ![option isKindOfClass:[NSNumber class]]) continue;
                NSScanner *scanner = [NSScanner scannerWithString:[option description]];
                NSInteger value;
                if ([scanner scanInteger:&value] && scanner.isAtEnd && value > 0) [seconds addObject:@(value)];
            }
            completeDeviceCommand(result, @"readLightSetTimeList", code, seconds.array);
        }];
    } else if ([method isEqualToString:@"setScreenDuration"]) {
        NSNumber *seconds = call.arguments[@"seconds"];
        if (![seconds isKindOfClass:[NSNumber class]] || seconds.integerValue <= 0) {
            result([FlutterError errorWithCode:@"invalid_duration" message:@"Invalid ES100 screen duration" details:nil]);
            return;
        }
        [manager setLightTime:seconds.integerValue Block:^(NSInteger code) {
            completeDeviceCommand(result, @"setLightTime", code, nil);
        }];
    } else if ([method isEqualToString:@"battery"]) {
        [ble.mgrDevice getBatteryInfo:^(NSInteger percent, NSInteger code, NSDictionary *info) {
            if (code == UTEDeviceErrorNil && (percent < 0 || percent > 100)) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    result([FlutterError errorWithCode:@"invalid_battery" message:@"Invalid ES100 battery level" details:@(percent)]);
                });
                return;
            }
            completeDeviceCommand(result, @"getBatteryInfo", code, @(percent));
        }];
    } else if ([method isEqualToString:@"range"]) {
        [self readRange:call.arguments record:record result:result];
    } else if ([method isEqualToString:@"pause"]) {
        [record pauseRecord:[call.arguments[@"session"] integerValue] Block:^(NSInteger code, UTEModelRecordPauseInfo *info) {
            complete(result, code, @(info.reslut));
        }];
    } else if ([method isEqualToString:@"resume"]) {
        [record resetRecord:[call.arguments[@"session"] integerValue] withScene:[call.arguments[@"scene"] integerValue]
                      Block:^(NSInteger code, UTEModelRecordInfo *info) { complete(result, code, @(info.reslut)); }];
    } else if ([method isEqualToString:@"files"]) {
        [record getRecordFileList:0 StartSession:0 OnlyOne:0 Block:^(NSInteger code, UTEModelRecordFileListInfo *model) {
            if (code == UTEDeviceErrorNil && (!model || (model.count > 0 && !model.fileArray.count))) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    result([FlutterError errorWithCode:@"invalid_directory" message:@"ES100 returned no directory data" details:nil]);
                });
                return;
            }
            NSMutableArray *files = [NSMutableArray array];
            for (UTEModelRecordFileInfo *file in model.fileArray) {
                [files addObject:@{@"session":@(file.fileName), @"size":@(file.fileSize), @"type":@(file.type)}];
            }
            complete(result, code, files);
        }];
    } else if ([method isEqualToString:@"encoding"]) {
        [record getRecordEncodingConfigurationBlock:^(NSInteger code, NSArray<UTEModelRecordEncodingConfig *> *configs) {
            NSMutableArray *values = [NSMutableArray array];
            for (UTEModelRecordEncodingConfig *c in configs) {
                [values addObject:@{@"type":@(c.type), @"channels":@(c.channal), @"sampleRate":@(c.sampleRate),
                                    @"bitRate":@(c.bitRate), @"bits":@(c.sampleBit)}];
            }
            complete(result, code, values);
        }];
    } else if ([method isEqualToString:@"start"]) {
        [record startRecord:UTERecordingSceneNormal Block:^(NSInteger code, UTEModelRecordInfo *info) {
            if (code == UTEDeviceErrorNil && info && info.reslut == UTERecordingResultSuccess) {
                [self emit:@"recording" data:@{@"id":device.identifier, @"active":@YES, @"session":@(info.sessionID)}];
            }
            complete(result, code, @{@"session":@(info.sessionID), @"result":@(info.reslut)});
        }];
    } else if ([method isEqualToString:@"stop"]) {
        [record stopRecordBlock:^(NSInteger code, UTEModelRecordStopInfo *info) {
            if (code == UTEDeviceErrorNil && info) {
                [self emit:@"recording" data:@{@"id":device.identifier, @"active":@NO, @"session":@(info.sessionID), @"saved":@(info.file_exist == 1)}];
            }
            complete(result, code, @{@"session":@(info.sessionID), @"saved":@(info.file_exist), @"size":@(info.file_size)});
        }];
    } else if ([method isEqualToString:@"status"]) {
        [record getRecordStatusBlock:^(NSInteger code, UTEModelRecordStatus *info) {
            complete(result, code, @(info.state));
        }];
    } else if ([method isEqualToString:@"storage"]) {
        [record getStorageCapacityInfoBlock:^(NSInteger code, UTEModelRecordStorageInfo *info) {
            completeDeviceCommand(result, @"getStorageCapacityInfoBlock", code,
                                  info ? @{@"totalKB":@(info.total), @"freeKB":@(info.free)} : nil);
        }];
    } else if ([method isEqualToString:@"wipeRecordings"]) {
        [self wipeRecordingsForRecordMgr:record result:result];
    } else {
        result(FlutterMethodNotImplemented);
    }
#endif
}
@end
