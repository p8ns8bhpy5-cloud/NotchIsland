#pragma once

#import <Foundation/Foundation.h>

@interface AxsNotchIslandConfig : NSObject
+ (instancetype)axs_notchisland_shared;
- (BOOL)axs_notchisland_isEnabled;
- (id)axs_notchisland_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (void)axs_notchisland_reload;
@end
