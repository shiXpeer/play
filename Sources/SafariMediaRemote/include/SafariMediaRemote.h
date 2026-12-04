#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, SafariMediaCommand) {
    SafariMediaCommandPlay = 0,
    SafariMediaCommandToggle = 2,
    SafariMediaCommandNext = 4,
    SafariMediaCommandPrevious = 5,
};

typedef NS_ENUM(NSInteger, SafariMediaResult) {
    SafariMediaResultSubmitted,
    SafariMediaResultNoSession,
    SafariMediaResultUnavailable,
    SafariMediaResultTimedOut,
};

/// Run on a background queue. Only the resolved local Safari session can receive a command.
SafariMediaResult SendSafariMediaCommand(SafariMediaCommand command);
