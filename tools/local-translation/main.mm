#import <Foundation/Foundation.h>
#import "EnglishTranslator.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 3 || (strcmp(argv[2],"en") && strcmp(argv[2],"my"))) return 2;
        NSData *data = [NSFileHandle.fileHandleWithStandardInput readDataToEndOfFile];
        if (data.length == 0 || data.length > 12000) return 2;
        NSString *input = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
        if (!input) return 2;
        NSError *error = nil;
        EnglishTranslator *model = [[EnglishTranslator alloc] initWithDirectory:@(argv[1]) error:&error];
        if (!model) return 3;
        model.translatesToBurmese = strcmp(argv[2],"my") == 0;
        NSMutableArray *lines = [NSMutableArray array];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:45];
        for (NSString *line in [input componentsSeparatedByString:@"\n"]) {
            if (![line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) {
                [lines addObject:line];
                continue;
            }
            if (![model fitsInput:line]) return 4;
            NSString *value = [model translate:line cancelled:^BOOL(NSUInteger bytes) {
                return [deadline timeIntervalSinceNow] < 0;
            } error:&error];
            if (!value.length) return 5;
            [lines addObject:value];
        }
        NSData *output = [[lines componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
        [NSFileHandle.fileHandleWithStandardOutput writeData:output];
    }
    return 0;
}

