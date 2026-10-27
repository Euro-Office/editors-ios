// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// x2t's result for a file that needs a password (missing or wrong)
static const int EODocumentErrorPassword = 91;

@interface EOEngine : NSObject

/// Process-wide setup. The directory holds DoctRenderer.config, sdkjs and fonts.
+ (BOOL)initializeWithRuntimeDirectory:(NSString *)runtimeDirectory NS_SWIFT_NAME(initialize(runtimeDirectory:));

/// Writes the font index (AllFonts.js, font_selection.bin) of the fonts in fontDirectories and the
/// system's fonts into indexDirectory, removing its other files. The index holds absolute paths,
/// so it is made on the device, again whenever the app's location changes.
+ (void)generateFontIndexWithFontDirectories:(NSArray<NSString *> *)fontDirectories indexDirectory:(NSString *)indexDirectory NS_SWIFT_NAME(generateFontIndex(fontDirectories:into:));

@end

/// A document open in the engine (eo::Document).
///
/// sdkjs is single-threaded: create, use and close an EODocument on one thread, and open only
/// one document per thread. After close, calls do nothing.
@interface EODocument : NSObject

/// Converts the file into tempDirectory and lays it out. Returns 0, x2t's error code
/// (EODocumentErrorPassword) or -1. Plain text's encoding and csv's delimiter are eo::TextOptions
/// (-1 to guess them, in the legacy encoding of language: "de", "zh-TW", ...).
- (int)openPath:(NSString *)path
    tempDirectory:(NSString *)tempDirectory
              password:(NSString *)password
          textEncoding:(int)textEncoding
         textDelimiter:(int)textDelimiter
              language:(NSString *)language
    NS_SWIFT_NAME(open(path:tempDirectory:password:textEncoding:textDelimiter:language:));

/// Runs JavaScript in the document's context; its result if that is a string, "" otherwise.
- (NSString *)execute:(NSString *)script;

@property (nonatomic, readonly) int pageCount;

/// Width and height in millimeters
- (CGSize)pageSizeAt:(int)page NS_SWIFT_NAME(pageSize(at:));

/// The area at (x, y), width x height pixels, of a page rendered at pageWidth x pageHeight pixels
- (nullable CGImageRef)renderTileOfPage:(int)page
                              pageWidth:(int)pageWidth
                             pageHeight:(int)pageHeight
                                      x:(int)x
                                      y:(int)y
                                  width:(int)width
                                 height:(int)height CF_RETURNS_RETAINED
    NS_SWIFT_NAME(renderTile(page:pageWidth:pageHeight:x:y:width:height:));

/// Saves to path in the format of extension ("docx", "pdf", ...). Returns 0, x2t's error code
/// or -1 for a format the engine can't write.
- (int)saveTo:(NSString *)path extension:(NSString *)extension NS_SWIFT_NAME(save(to:extension:));

/// Presentations: converts sdkjs' themes once for previews and setTheme; returns their count.
- (int)prepareThemes;

- (void)close;

@end

NS_ASSUME_NONNULL_END
