#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

/// Evolved from VControlScreen's DisplayBridge for XuanSiDesk macOS Host Virtual Display Engine.

@interface CGVirtualDisplayMode : NSObject

@property(readonly, nonatomic) double refreshRate;
@property(readonly, nonatomic) unsigned int height;
@property(readonly, nonatomic) unsigned int width;

- (nonnull instancetype)initWithWidth:(unsigned int)width
                               height:(unsigned int)height
                          refreshRate:(double)refreshRate;

@end

@interface CGVirtualDisplaySettings : NSObject

@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic, nonnull) NSArray *modes;

@end

@interface CGVirtualDisplayDescriptor : NSObject

@property(nonatomic) unsigned int vendorID;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic) CGPoint whitePoint;
@property(retain, nonatomic, nonnull) NSString *name;
@property(retain, nonatomic, nonnull) dispatch_queue_t queue;
@property(copy, nonatomic, nullable) id terminationHandler;

@end

@interface CGVirtualDisplay : NSObject

@property(readonly, nonatomic) unsigned int displayID;

- (nonnull instancetype)initWithDescriptor:(nonnull CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(nonnull CGVirtualDisplaySettings *)settings;

@end

typedef struct {
    uint32_t modeNumber;
    uint32_t flags;
    uint32_t width;
    uint32_t height;
    uint32_t depth;
    uint8_t unknown[170];
    uint16_t freq;
    uint8_t moreUnknown[16];
    float density;
} CGSDisplayMode;

void CGSGetCurrentDisplayMode(CGDirectDisplayID display, int * _Nonnull modeNum);
void CGSConfigureDisplayMode(CGDisplayConfigRef _Nullable config, CGDirectDisplayID display, int modeNum);
void CGSGetNumberOfDisplayModes(CGDirectDisplayID display, int * _Nonnull nModes);
void CGSGetDisplayModeDescriptionOfLength(CGDirectDisplayID display, int idx, CGSDisplayMode * _Nonnull mode, int length);
