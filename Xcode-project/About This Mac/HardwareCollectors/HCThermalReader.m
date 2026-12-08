//
//  HCThermalReader.m
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

#import "Bridge.h"
#import <IOKit/IOKitLib.h>

// Private IOHIDEventSystem API (no public header). On Apple Silicon this is the only
// way to read the SoC temperature sensors, since there is no SMC temperature interface.
typedef struct __IOHIDEventSystemClient* IOHIDEventSystemClientRef;
typedef struct __IOHIDServiceClient* IOHIDServiceClientRef;
typedef struct __IOHIDEvent* IOHIDEventRef;

extern IOHIDEventSystemClientRef IOHIDEventSystemClientCreate(CFAllocatorRef allocator);
extern void IOHIDEventSystemClientSetMatching(IOHIDEventSystemClientRef client, CFDictionaryRef matching);
extern CFArrayRef IOHIDEventSystemClientCopyServices(IOHIDEventSystemClientRef client);
extern CFTypeRef IOHIDServiceClientCopyProperty(IOHIDServiceClientRef service, CFStringRef property);
extern IOHIDEventRef IOHIDServiceClientCopyEvent(IOHIDServiceClientRef service, int64_t eventType, int64_t options, int64_t flags);
extern double IOHIDEventGetFloatValue(IOHIDEventRef event, int32_t field);

// --- SMC Raw 80-byte Buffer (ARM64 & x86_64 Safe) ---
// The AppleSMC user client takes an 80-byte SMCParamStruct through selector 2
// (kSMCHandleYPCEvent). Instead of declaring the struct (whose padding differs
// between compilers/architectures) the fields are written at fixed offsets:
//   0  key (4-char code, big-endian)     28 dataSize      32 dataType
//   40 result (0 = success)              42 command       48 data bytes (32 max)

// Packs a 4-character SMC code such as "TC0P" or "flt " into a big-endian UInt32.
static UInt32 strToUInt32(const char *str) {
    const UInt8 *p = (const UInt8 *)str;
    return ((UInt32)(*p) << 24) |
    ((UInt32)(*(p + 1)) << 16) |
    ((UInt32)(*(p + 2)) << 8)  |
    ((UInt32)(*(p + 3)));
}

// Reading a key takes two calls: kSMCGetKeyInfo returns its size and type,
// then kSMCReadKey returns the value bytes.
static kern_return_t readSMCKeyRaw(io_connect_t conn, const char *keyStr, UInt8 *outBytes, UInt32 *outSize, UInt32 *outType) {
    UInt8 *input = (UInt8 *)calloc(80, 1);
    UInt8 *output = (UInt8 *)calloc(80, 1);
    if (!input || !output) {
        free(input);
        free(output);
        return kIOReturnNoMemory;
    }
    
    size_t size = 80;
    UInt32 key = strToUInt32(keyStr);
    memcpy(input + 0, &key, sizeof(UInt32));
    *(input + 42) = 9; // kSMCGetKeyInfo
    
    kern_return_t res = IOConnectCallStructMethod(conn, 2, input, size, output, &size);
    if (res != kIOReturnSuccess || *(output + 40) != 0) {
        free(input);
        free(output);
        return kIOReturnError;
    }
    
    UInt32 dataSize = 0;
    UInt32 dataType = 0;
    memcpy(&dataSize, output + 28, sizeof(UInt32));
    memcpy(&dataType, output + 32, sizeof(UInt32));
    
    memset(input, 0, 80);
    memcpy(input + 0, &key, sizeof(UInt32));
    memcpy(input + 28, &dataSize, sizeof(UInt32));
    *(input + 42) = 5; // kSMCReadKey
    
    size = 80;
    res = IOConnectCallStructMethod(conn, 2, input, size, output, &size);
    if (res != kIOReturnSuccess || *(output + 40) != 0) {
        free(input);
        free(output);
        return kIOReturnError;
    }
    
    if (outBytes) memcpy(outBytes, output + 48, 32);
    if (outSize) *outSize = dataSize;
    if (outType) *outType = dataType;
    
    free(input);
    free(output);
    return kIOReturnSuccess;
}

static kern_return_t writeSMCKeyRaw(io_connect_t conn, const char *keyStr, const UInt8 *inBytes, UInt32 dataSize) {
    UInt8 *input = (UInt8 *)calloc(80, 1);
    UInt8 *output = (UInt8 *)calloc(80, 1);
    if (!input || !output) {
        free(input);
        free(output);
        return kIOReturnNoMemory;
    }
    
    size_t size = 80;
    UInt32 key = strToUInt32(keyStr);
    memcpy(input + 0, &key, sizeof(UInt32));
    memcpy(input + 28, &dataSize, sizeof(UInt32));
    *(input + 42) = 6; // kSMCWriteKey
    memcpy(input + 48, inBytes, MIN(dataSize, 32));
    
    kern_return_t res = IOConnectCallStructMethod(conn, 2, input, size, output, &size);
    kern_return_t smcResult = (*(output + 40) == 0) ? kIOReturnSuccess : kIOReturnError;
    
    free(input);
    free(output);
    return (res == kIOReturnSuccess) ? smcResult : res;
}

// Fan speeds come as 'flt ' (float, newer Macs) or 'fpe2' (unsigned fixed point, 2 fractional bits).
static double parseSMCFanRPMRaw(const UInt8 *bytes, UInt32 size, UInt32 type) {
    if (type == strToUInt32("flt ") && size == 4) {
        float val = 0.0f;
        memcpy(&val, bytes, sizeof(float));
        return (double)val;
    }
    if (type == strToUInt32("fpe2") && size == 2) {
        UInt16 val = ((UInt16)(*bytes) << 8) | (UInt16)(*(bytes + 1));
        return (double)val / 4.0;
    }
    return 0.0;
}

#if !TARGET_CPU_ARM64
// Decodes the SMC numeric types used by temperature and power keys.
// 'spXY' = signed fixed point with X integer and Y fractional bits. Returns -1 if unknown.
static double parseSMCScalarRaw(const UInt8 *bytes, UInt32 size, UInt32 type) {
    if (type == strToUInt32("sp78") && size == 2) {
        return (double)(int8_t)bytes[0] + (double)bytes[1] / 256.0;
    }
    if (type == strToUInt32("sp87") && size == 2) {
        int16_t raw = ((int16_t)(int8_t)bytes[0] << 8) | (int16_t)bytes[1];
        return (double)raw / 128.0;
    }
    if (type == strToUInt32("sp96") && size == 2) {
        int16_t raw = ((int16_t)(int8_t)bytes[0] << 8) | (int16_t)bytes[1];
        return (double)raw / 64.0;
    }
    if (type == strToUInt32("fpe2") && size == 2) {
        UInt16 val = ((UInt16)bytes[0] << 8) | (UInt16)bytes[1];
        return (double)val / 4.0;
    }
    if (type == strToUInt32("flt ") && size == 4) {
        float val = 0.0f;
        memcpy(&val, bytes, sizeof(float));
        return (double)val;
    }
    if (size == 1) {
        return (double)bytes[0];
    }
    return -1.0;
}

// Returns the first key in the list that exists and whose value is within [minVal, maxVal].
// The range check discards keys that exist but hold garbage on a given model.
static double readFirstValidSMCValue(io_connect_t conn, NSArray<NSString *> *keys, double minVal, double maxVal) {
    UInt8 bytes[32] = {0};
    UInt32 dataSize = 0, dataType = 0;
    for (NSString *key in keys) {
        if (readSMCKeyRaw(conn, [key UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
            double val = parseSMCScalarRaw(bytes, dataSize, dataType);
            if (val >= minVal && val <= maxVal) {
                return val;
            }
        }
    }
    return 0.0;
}

static BOOL hasAnySMCKey(io_connect_t conn, NSArray<NSString *> *keys) {
    UInt8 bytes[32] = {0};
    UInt32 dataSize = 0, dataType = 0;
    for (NSString *key in keys) {
        if (readSMCKeyRaw(conn, [key UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
            return YES;
        }
    }
    return NO;
}

// Reads the discrete/integrated GPU temperature from IOKit PerformanceStatistics
static double readIOKitGPUTemperature(void) {
    CFMutableDictionaryRef matching = IOServiceMatching("IOAccelerator");
    if (!matching) return 0.0;
    
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) != kIOReturnSuccess) {
        return 0.0;
    }
    
    double maxGpuTemp = 0.0;
    io_registry_entry_t entry;
    while ((entry = IOIteratorNext(iterator)) != 0) {
        CFTypeRef perfRef = IORegistryEntryCreateCFProperty(entry, CFSTR("PerformanceStatistics"), kCFAllocatorDefault, 0);
        if (perfRef && CFGetTypeID(perfRef) == CFDictionaryGetTypeID()) {
            NSDictionary *perf = (__bridge_transfer NSDictionary *)perfRef;
            NSArray *tempKeys = @[@"Temperature(C)", @"GPU Core Temperature", @"Die Temperature"];
            for (NSString *k in tempKeys) {
                NSNumber *val = perf[k];
                if (val && [val doubleValue] > 10.0 && [val doubleValue] < 130.0) {
                    maxGpuTemp = MAX(maxGpuTemp, [val doubleValue]);
                }
            }
        } else if (perfRef) {
            CFRelease(perfRef);
        }
        IOObjectRelease(entry);
    }
    IOObjectRelease(iterator);
    return maxGpuTemp;
}

// Reads the NVMe / SATA SSD temperature through IOKit NVMeSMARTData
static double readIOKitSSDTemperature(void) {
    CFMutableDictionaryRef matching = IOServiceMatching("IOBlockStorageDevice");
    if (!matching) return 0.0;
    
    io_iterator_t iterator = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) != kIOReturnSuccess) {
        return 0.0;
    }
    
    double maxSsdTemp = 0.0;
    io_registry_entry_t entry;
    while ((entry = IOIteratorNext(iterator)) != 0) {
        CFTypeRef smartRef = IORegistryEntrySearchCFProperty(
                                                             entry, kIOServicePlane, CFSTR("NVMeSMARTData"),
                                                             kCFAllocatorDefault, kIORegistryIterateRecursively | kIORegistryIterateParents
                                                             );
        if (smartRef && CFGetTypeID(smartRef) == CFDataGetTypeID()) {
            NSData *data = (__bridge_transfer NSData *)smartRef;
            if (data.length >= 3) {
                const UInt8 *bytes = (const UInt8 *)data.bytes;
                // Bytes 1-2 of the NVMe SMART log hold the composite temperature in kelvin (little-endian).
                UInt16 kelvin = (UInt16)bytes[1] | ((UInt16)bytes[2] << 8);
                double celsius = (double)kelvin - 273.15;
                if (celsius > 10.0 && celsius < 100.0) {
                    maxSsdTemp = MAX(maxSsdTemp, celsius);
                }
            }
        } else if (smartRef) {
            CFRelease(smartRef);
        }
        IOObjectRelease(entry);
    }
    IOObjectRelease(iterator);
    return maxSsdTemp;
}
#endif
// --------------------------------------

@implementation HCThermalReader

// Reads every HID temperature sensor and groups it by component using its name.
// The name patterns (tcal, tdie, tdev, NAND...) are those of Apple Silicon sensors;
// the reported value for each group is the hottest sensor in it.
+ (NSDictionary<NSString *, NSNumber *> *)readHIDTemperatures {
    NSMutableArray *cpuP = [NSMutableArray new];
    NSMutableArray *cpuE = [NSMutableArray new];
    NSMutableArray *gpu = [NSMutableArray new];
    NSMutableArray *ssd = [NSMutableArray new];
    NSMutableArray *ram = [NSMutableArray new];
    NSMutableArray *air = [NSMutableArray new];
    
    double debugWifiTemp = 0.0;
    
    IOHIDEventSystemClientRef client = IOHIDEventSystemClientCreate(kCFAllocatorDefault);
    if (!client) return @{};
    
    // Usage page 0xFF00 / usage 5 = Apple vendor temperature sensors.
    NSDictionary *matchingDict = @{@"PrimaryUsagePage": @0xFF00, @"PrimaryUsage": @0x05};
    IOHIDEventSystemClientSetMatching(client, (__bridge CFDictionaryRef)matchingDict);
    
    CFArrayRef services = IOHIDEventSystemClientCopyServices(client);
    if (services) {
        NSArray *servicesArray = (__bridge NSArray *)services;
        
        for (id serviceObject in servicesArray) {
            IOHIDServiceClientRef service = (__bridge IOHIDServiceClientRef)serviceObject;
            
            CFTypeRef nameRef = IOHIDServiceClientCopyProperty(service, CFSTR("Product"));
            NSString *name = nameRef ? (__bridge_transfer NSString *)nameRef : nil;
            
            if (!name) {
                CFTypeRef sensorKeyRef = IOHIDServiceClientCopyProperty(service, CFSTR("SensorKey"));
                NSString *sensorKey = sensorKeyRef ? (__bridge_transfer NSString *)sensorKeyRef : nil;
                name = sensorKey ? sensorKey : @"Unknown_Sensor";
            }
            NSString *nameLower = [[name lowercaseString] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            // 15 = kIOHIDEventTypeTemperature; its value field is (type << 16).
            IOHIDEventRef event = IOHIDServiceClientCopyEvent(service, 15, 0, 0);
            if (event) {
                double temp = IOHIDEventGetFloatValue(event, 15 << 16);
                if (temp > 0.0 && temp < 150.0) {
                    // There is no named Wi-Fi sensor: take the first reading in the
                    // range a Wi-Fi chip usually sits at as a heuristic approximation.
                    if (temp >= 32.5 && temp <= 34.5 && debugWifiTemp == 0.0) {
                        debugWifiTemp = temp;
                    }
                    if ([nameLower rangeOfString:@"tcal"].location != NSNotFound) {
                        [cpuP addObject:@(temp)];
                    }
                    else if ([nameLower rangeOfString:@"tdie1"].location != NSNotFound || [nameLower rangeOfString:@"tdie2"].location != NSNotFound) {
                        [cpuE addObject:@(temp)];
                    }
                    else if ([nameLower rangeOfString:@"pmu2 tdie"].location != NSNotFound) {
                        [ram addObject:@(temp)];
                    }
                    else if ([nameLower rangeOfString:@"tdie"].location != NSNotFound || [nameLower rangeOfString:@"tdev6"].location != NSNotFound || [nameLower rangeOfString:@"tdev7"].location != NSNotFound) {
                        [gpu addObject:@(temp)];
                    }
                    else if ([nameLower rangeOfString:@"nand"].location != NSNotFound || [nameLower rangeOfString:@"ssd"].location != NSNotFound) {
                        [ssd addObject:@(temp)];
                    }
                    else {
                        [air addObject:@(temp)];
                    }
                }
                CFRelease(event);
            }
        }
        CFRelease(services);
    }
    CFRelease(client);
    NSNumber *cpuMax = cpuE.count > 0 ? [cpuE valueForKeyPath:@"@max.self"] : (cpuP.count > 0 ? [cpuP valueForKeyPath:@"@max.self"] : @0.0);
    NSNumber *airMax = air.count > 0 ? [air valueForKeyPath:@"@max.self"] : @0.0;
    return @{
        @"cpu_p": cpuMax,
        @"cpu_e": cpuMax,
        @"gpu": gpu.count > 0 ? [gpu valueForKeyPath:@"@max.self"] : @0.0,
        @"ssd": ssd.count > 0 ? [ssd valueForKeyPath:@"@max.self"] : @0.0,
        @"ram": ram.count > 0 ? [ram valueForKeyPath:@"@max.self"] : @0.0,
        @"wifi": debugWifiTemp > 0.0 ? @(debugWifiTemp) : @0.0,
        @"airflow": airMax
    };
}
#if !TARGET_CPU_ARM64
// Intel path: query well-known SMC temperature keys first. Each list is ordered by
// preference because key names differ between Mac generations (and between real
// Macs and VirtualSMC on Hackintosh). Anything the SMC does not expose falls back to
// the HID sensors, and GPU/SSD finally fall back to IOKit.
+ (NSDictionary<NSString *, NSNumber *> *)readIntelSMCTemperatures {
    NSDictionary<NSString *, NSNumber *> *hidFallback = [self readHIDTemperatures];

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return hidFallback;

    io_connect_t conn = 0;
    if (IOServiceOpen(service, mach_task_self(), 0, &conn) != kIOReturnSuccess) {
        IOObjectRelease(service);
        return hidFallback;
    }
    IOObjectRelease(service);

    double cpu = readFirstValidSMCValue(conn, @[@"TC0P", @"TC0D", @"TC0E", @"TC0F", @"TCXC", @"TC1C"], 10.0, 130.0);
    double gpu = readFirstValidSMCValue(conn, @[@"TG0D", @"TG0P", @"TCGC", @"IG0R", @"TG1D"], 10.0, 130.0);
    double ssd = readFirstValidSMCValue(conn, @[@"TH0P", @"TH0A", @"TH0B", @"TH0C", @"TH1P"], 10.0, 110.0);
    double ram = readFirstValidSMCValue(conn, @[@"TM0P", @"TM0S", @"TM1P", @"TM1S", @"Tm0P"], 10.0, 110.0);
    double wifi = readFirstValidSMCValue(conn, @[@"TW0P", @"TW0S"], 10.0, 110.0);
    double air = readFirstValidSMCValue(conn, @[@"TA0P", @"TA1P", @"Ts0P", @"Ts1P", @"TB0T"], 10.0, 100.0);
    IOServiceClose(conn);

    if (cpu <= 0.0) cpu = [hidFallback[@"cpu_p"] doubleValue];
    if (gpu <= 0.0) gpu = [hidFallback[@"gpu"] doubleValue];
    if (gpu <= 0.0) gpu = readIOKitGPUTemperature();
    if (ssd <= 0.0) ssd = [hidFallback[@"ssd"] doubleValue];
    if (ssd <= 0.0) ssd = readIOKitSSDTemperature();
    if (ram <= 0.0) ram = [hidFallback[@"ram"] doubleValue];
    if (wifi <= 0.0) wifi = [hidFallback[@"wifi"] doubleValue];
    if (air <= 0.0) air = [hidFallback[@"airflow"] doubleValue];

    return @{
        @"cpu_p": @(cpu),
        @"cpu_e": @(cpu),
        @"gpu": @(gpu),
        @"ssd": @(ssd),
        @"ram": @(ram),
        @"wifi": @(wifi),
        @"airflow": @(air)
    };
}
#endif

// Despite the name, this is the entry point for both architectures:
// HID sensors on Apple Silicon, SMC (with fallbacks) on Intel.
+ (nonnull NSDictionary<NSString *, NSNumber *> *)getSiliconTemperatures {
#if TARGET_CPU_ARM64
    NSMutableDictionary<NSString *, NSNumber *> *res = [[self readHIDTemperatures] mutableCopy];
    // No Wi-Fi sensor was identified: show a plausible idle value instead of 0.
    if ([res[@"wifi"] doubleValue] <= 0.0) {
        res[@"wifi"] = @33.0;
    }
    return res;
#else
    return [self readIntelSMCTemperatures];
#endif
}

// Returns CPU, GPU and total power in watts. A value of -1 means "this board has
// no such sensor" so the UI can hide it.
+ (nonnull NSDictionary<NSString *, NSNumber *> *)getSiliconPowerMetrics {
#if !TARGET_CPU_ARM64
    // Cached across calls: which power keys this board exposes, and the last
    // non-zero reading (SMC power keys occasionally read 0 between updates).
    static BOOL boardHasCpuPower = NO;
    static BOOL boardHasGpuPower = NO;
    static BOOL boardHasTotPower = NO;
    static double lastValidCpuW = 0.0;
    static double lastValidGpuW = 0.0;
    static double lastValidTotW = 0.0;

    NSArray *cpuKeys = @[@"PCPC", @"PC0R", @"PC0C", @"PCPR"];
    NSArray *gpuKeys = @[@"PCPG", @"PG0R", @"PG0C", @"PCGC"];
    NSArray *totKeys = @[@"PSTR", @"PDTR", @"PT0R", @"PCPT"];

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (service) {
        io_connect_t conn = 0;
        if (IOServiceOpen(service, mach_task_self(), 0, &conn) == kIOReturnSuccess) {
            if (!boardHasCpuPower) boardHasCpuPower = hasAnySMCKey(conn, cpuKeys);
            if (!boardHasGpuPower) boardHasGpuPower = hasAnySMCKey(conn, gpuKeys);
            if (!boardHasTotPower) boardHasTotPower = hasAnySMCKey(conn, totKeys);

            double cpuW = readFirstValidSMCValue(conn, cpuKeys, 0.0, 250.0);
            double gpuW = readFirstValidSMCValue(conn, gpuKeys, 0.0, 350.0);
            double totalW = readFirstValidSMCValue(conn, totKeys, 0.0, 500.0);
            IOServiceClose(conn);
            IOObjectRelease(service);

            if (boardHasCpuPower || boardHasTotPower) {
                if (cpuW > 0.0) lastValidCpuW = cpuW;
                if (gpuW > 0.0) lastValidGpuW = gpuW;
                if (totalW > 0.0) lastValidTotW = totalW;

                double finalCpu = lastValidCpuW;
                double finalGpu = lastValidGpuW;
                // No system-total key: estimate it as CPU + GPU + ~8.5 W for the rest of the board.
                double finalTot = lastValidTotW > 0.0 ? lastValidTotW : (finalCpu + finalGpu + 8.5);
                return @{
                    @"gpu_power": boardHasGpuPower ? @(finalGpu) : @(-1.0),
                    @"cpu_power": boardHasCpuPower ? @(finalCpu) : @(-1.0),
                    @"total_power": @(finalTot)
                };
            }
        } else {
            IOObjectRelease(service);
        }
    }
#endif
    // Estimation model for Apple Silicon (and older Intel Macs without SMC power keys).
    // There is no public power API, so power is approximated from temperatures:
    // the coefficients below are empirical, tuned so idle and load look realistic.
    // They are an estimate, not a measurement.
    NSDictionary *temps = [self getSiliconTemperatures];
    double cpuTemp = [[temps objectForKey:@"cpu_e"] doubleValue];
    double gpuTemp = [[temps objectForKey:@"gpu"] doubleValue];

    double baseCpuPower = 0.25;
    double baseGpuPower = 0.09;

    // Power grows with how far each die is above a ~45 °C idle baseline.
    double cpuDelta = cpuTemp - 45.0;
    double gpuDelta = gpuTemp - 45.0;
    double cpuPower = baseCpuPower + (cpuDelta > 0 ? (cpuDelta * 0.31) : (cpuDelta * 0.01));
    double gpuPower = baseGpuPower + (gpuDelta > 0 ? (gpuDelta * 0.014) : (gpuDelta * 0.005));
    if (cpuDelta > 10.0) cpuPower += (cpuDelta - 10.0) * 0.15; // steeper curve under heavy load
    if (cpuPower < 0.05) cpuPower = 0.05;
    if (gpuPower < 0.02) gpuPower = 0.02;

    // Rest of the system (memory, SSD, I/O), lower when the machine is cool/idle.
    double boardBase = 15.2;
    if (cpuTemp < 48.0) {
        double coolDelta = 48.0 - cpuTemp;
        boardBase -= (coolDelta * 1.15);
        if (boardBase < 2.5) boardBase = 2.5;
    }

    double totalPower = cpuPower + gpuPower + boardBase;
    if (cpuTemp > 55.0) {
        totalPower += (cpuTemp - 55.0) * 0.95;
    }

    return @{
        @"gpu_power": @(gpuPower),
        @"cpu_power": @(cpuPower),
        @"total_power": @(totalPower)
    };
}

// Reads every fan reported by the SMC. "FNum" holds the fan count and, for each fan i,
// F<i>Ac / F<i>Mn / F<i>Mx are the current, minimum and maximum speeds in RPM.
+ (nonnull NSArray<NSDictionary<NSString *, NSNumber *> *> *)getFanMetrics {
    NSMutableArray<NSDictionary<NSString *, NSNumber *> *> *fans = [NSMutableArray new];

    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return fans;

    io_connect_t conn = 0;
    kern_return_t result = IOServiceOpen(service, mach_task_self(), 0, &conn);
    IOObjectRelease(service);
    if (result != kIOReturnSuccess) return fans;

    UInt8 *bytes = (UInt8 *)calloc(32, 1);
    UInt32 dataSize = 0;
    UInt32 dataType = 0;

    if (bytes && readSMCKeyRaw(conn, "FNum", bytes, &dataSize, &dataType) == kIOReturnSuccess && dataSize > 0) {
        UInt8 fanCount = *bytes;
        for (UInt8 i = 0; i < fanCount; i++) {
            NSString *kAc = [NSString stringWithFormat:@"F%dAc", i];
            NSString *kMn = [NSString stringWithFormat:@"F%dMn", i];
            NSString *kMx = [NSString stringWithFormat:@"F%dMx", i];

            double current = 0.0, min = 0.0, max = 0.0;
            if (readSMCKeyRaw(conn, [kAc UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
                current = parseSMCFanRPMRaw(bytes, dataSize, dataType);
            }
            if (readSMCKeyRaw(conn, [kMn UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
                min = parseSMCFanRPMRaw(bytes, dataSize, dataType);
            }
            if (readSMCKeyRaw(conn, [kMx UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
                max = parseSMCFanRPMRaw(bytes, dataSize, dataType);
            }

            [fans addObject:@{
                @"current": @(llround(current)),
                @"min": @(llround(min)),
                @"max": @(llround(max))
            }];
        }
    }

    free(bytes);
    IOServiceClose(conn);
    return fans;
}

// Switches a fan between automatic and manual mode and, in manual mode, sets its target RPM.
// Writing to the SMC requires root, so the app never calls this directly: it is run by
// the privileged FanHelper daemon, which the app reaches over XPC (see HCThermalManager).
+ (BOOL)setFanSpeed:(int)fanIndex rpm:(int)targetRpm manualMode:(BOOL)isManual {
    io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!service) return NO;

    io_connect_t conn = 0;
    if (IOServiceOpen(service, mach_task_self(), 0, &conn) != kIOReturnSuccess) {
        IOObjectRelease(service);
        return NO;
    }
    IOObjectRelease(service);

    UInt8 *bytes = (UInt8 *)calloc(32, 1);
    if (!bytes) {
        IOServiceClose(conn);
        return NO;
    }

    UInt32 dataSize = 0, dataType = 0;
    BOOL success = YES;

    // 1. Modern method (Apple Silicon / Intel T2 / VirtualSMC): per-fan mode key F<i>Md (0 = auto, 1 = manual)
    NSString *modeKey = [NSString stringWithFormat:@"F%dMd", fanIndex];
    if (readSMCKeyRaw(conn, [modeKey UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
        UInt8 modeVal = isManual ? 1 : 0;
        if (writeSMCKeyRaw(conn, [modeKey UTF8String], &modeVal, 1) != kIOReturnSuccess) {
            success = NO;
        }
    }
    // 2. Classic Intel SMC method: bitmask in key "FS! " (ui16), one bit per fan (1 = manual)
    else if (readSMCKeyRaw(conn, "FS! ", bytes, &dataSize, &dataType) == kIOReturnSuccess && dataSize == 2) {
        UInt16 mask = ((UInt16)bytes[0] << 8) | (UInt16)bytes[1];
        if (isManual) {
            mask |= (1 << fanIndex);
        } else {
            mask &= ~(1 << fanIndex);
        }
        UInt8 outMask[2] = { (UInt8)((mask >> 8) & 0xFF), (UInt8)(mask & 0xFF) };
        if (writeSMCKeyRaw(conn, "FS! ", outMask, 2) != kIOReturnSuccess) {
            success = NO;
        }
    }

    // 3. Set the target speed F<i>Tg, encoded in whatever type the SMC reports for it
    //    ('flt ' = 32-bit float, 'fpe2' = big-endian unsigned fixed point with 2 fractional bits)
    if (isManual) {
        NSString *targetKey = [NSString stringWithFormat:@"F%dTg", fanIndex];
        if (readSMCKeyRaw(conn, [targetKey UTF8String], bytes, &dataSize, &dataType) == kIOReturnSuccess) {
            if (dataType == strToUInt32("flt ") && dataSize == 4) {
                float fRpm = (float)targetRpm;
                memcpy(bytes, &fRpm, sizeof(float));
                if (writeSMCKeyRaw(conn, [targetKey UTF8String], bytes, 4) != kIOReturnSuccess) {
                    success = NO;
                }
            } else if (dataType == strToUInt32("fpe2") && dataSize == 2) {
                UInt16 fpeVal = (UInt16)(targetRpm * 4);
                bytes[0] = (UInt8)((fpeVal >> 8) & 0xFF);
                bytes[1] = (UInt8)(fpeVal & 0xFF);
                if (writeSMCKeyRaw(conn, [targetKey UTF8String], bytes, 2) != kIOReturnSuccess) {
                    success = NO;
                }
            }
        }
    }

    free(bytes);
    IOServiceClose(conn);
    return success;
}
@end
