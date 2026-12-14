#pragma once

#import <Preferences/PSTableCell.h>
#import <Preferences/PSSpecifier.h>
#include <math.h>

@protocol AxsNotchIslandSliderCellHandler <NSObject>
- (double)axs_notchisland_sliderValueForSpecifier:(PSSpecifier *)specifier;
- (void)axs_notchisland_setSliderValue:(double)value specifier:(PSSpecifier *)specifier;
@end

@interface AxsNotchIslandSliderCell : PSTableCell
@property (nonatomic, weak) id<AxsNotchIslandSliderCellHandler> handler;
- (void)axs_notchisland_reloadState;
@end
