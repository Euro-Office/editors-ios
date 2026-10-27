// SPDX-FileCopyrightText: 2026 Euro-Office contributors
// SPDX-License-Identifier: AGPL-3.0-only

#import "EOEngine.h"

#include "Document.h"
#include "DesktopEditor/fontengine/FontsAssistant.h"

#include <memory>

static std::wstring ToWide(NSString *value)
{
    NSData *utf32 = [value dataUsingEncoding:NSUTF32LittleEndianStringEncoding];
    return std::wstring(static_cast<const wchar_t *>(utf32.bytes), utf32.length / sizeof(wchar_t));
}

@implementation EOEngine

+ (BOOL)initializeWithRuntimeDirectory:(NSString *)runtimeDirectory
{
    return eo::Document::Initialize(ToWide(runtimeDirectory));
}

+ (void)generateFontIndexWithFontDirectories:(NSArray<NSString *> *)fontDirectories indexDirectory:(NSString *)indexDirectory
{
    std::vector<std::wstring> directories;
    for (NSString *directory in fontDirectories)
        directories.push_back(ToWide(directory));
    ASC::CFontsAssistant(directories, ToWide(indexDirectory)).Check();
}

@end

@implementation EODocument
{
    std::unique_ptr<eo::Document> _document;
}

- (instancetype)init
{
    if (self = [super init])
        _document = std::make_unique<eo::Document>();
    return self;
}

- (int)openPath:(NSString *)path
    tempDirectory:(NSString *)tempDirectory
              password:(NSString *)password
          textEncoding:(int)textEncoding
         textDelimiter:(int)textDelimiter
              language:(NSString *)language
{
    if (!_document)
        return -1;
    eo::TextOptions text;
    text.encoding = textEncoding;
    text.delimiter = textDelimiter;
    return _document->Open(ToWide(path), ToWide(tempDirectory), ToWide(password), text, ToWide(language));
}

- (NSString *)execute:(NSString *)script
{
    if (!_document)
        return @"";
    std::string result = _document->Execute(ToWide(script));
    return [[NSString alloc] initWithBytes:result.data() length:result.size() encoding:NSUTF8StringEncoding] ?: @"";
}

- (int)pageCount
{
    return _document ? _document->GetPageCount() : 0;
}

- (CGSize)pageSizeAt:(int)page
{
    if (!_document)
        return CGSizeZero;
    eo::PageSize size = _document->GetPageSize(page);
    return CGSizeMake(size.widthMm, size.heightMm);
}

- (CGImageRef)renderTileOfPage:(int)page
                     pageWidth:(int)pageWidth
                    pageHeight:(int)pageHeight
                             x:(int)x
                             y:(int)y
                         width:(int)width
                        height:(int)height
{
    if (!_document || width <= 0 || height <= 0)
        return nil;
    size_t bytesPerRow = (size_t)width * 4;
    NSMutableData *pixels = [NSMutableData dataWithLength:bytesPerRow * height];
    if (!_document->RenderTile(page, pageWidth, pageHeight, x, y, width, height,
                               static_cast<unsigned char *>(pixels.mutableBytes), false))
        return nil;

    CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef image = CGImageCreate(width, height, 8, 32, bytesPerRow, colorSpace,
                                     kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst,
                                     provider, nullptr, false, kCGRenderingIntentDefault);
    CGColorSpaceRelease(colorSpace);
    CGDataProviderRelease(provider);
    return image;
}

- (int)saveTo:(NSString *)path extension:(NSString *)extension
{
    return _document ? _document->Save(ToWide(path), ToWide(extension)) : -1;
}

- (int)prepareThemes
{
    return _document ? _document->PrepareThemes() : 0;
}

- (void)close
{
    if (!_document)
        return;
    _document->Close();
    _document.reset();
}

@end
