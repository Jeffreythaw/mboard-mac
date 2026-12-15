#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
@interface EnglishTranslator : NSObject
@property(nonatomic) BOOL translatesToBurmese;
- (nullable instancetype)initWithDirectory:(NSString *)directory error:(NSError **)error;
- (BOOL)fitsInput:(NSString *)text;
// The callback receives the next layer's estimated scratch space in bytes.
- (nullable NSString *)translate:(NSString *)text cancelled:(BOOL (^)(NSUInteger))cancelled error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
