//
//  Bridge.h
//  About This Mac
//
//  Created by iTGemini on 26.11.2026.
//

#ifndef Bridge_h
#define Bridge_h

#import <Foundation/Foundation.h>

@interface HCThermalReader : NSObject

+ (nonnull NSDictionary<NSString *, NSNumber *> *)getSiliconTemperatures;
+ (nonnull NSDictionary<NSString *, NSNumber *> *)getSiliconPowerMetrics;
+ (nonnull NSArray<NSDictionary<NSString *, NSNumber *> *> *)getFanMetrics;
+ (BOOL)setFanSpeed:(int)fanIndex rpm:(int)targetRpm manualMode:(BOOL)isManual;

@end

#endif /* Bridge_h */

