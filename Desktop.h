#import <Foundation/Foundation.h>

@interface AgentDesktop : NSObject
- (BOOL)updateForClosedLid:(BOOL)closed NS_SWIFT_NAME(update(closed:));
@end
