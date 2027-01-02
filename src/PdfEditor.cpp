/* -*- mode: c++; indent-tabs-mode: nil -*- */
/*
    Qore pdf module

    Copyright (C) 2026 Qore Technologies, s.r.o.

    Permission is hereby granted, free of charge, to any person obtaining a
    copy of this software and associated documentation files (the "Software"),
    to deal in the Software without restriction, including without limitation
    the rights to use, copy, modify, merge, publish, distribute, sublicense,
    and/or sell copies of the Software, and to permit persons to whom the
    Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in
    all copies or substantial portions of the Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
    IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
    FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
    AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
    LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
    FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
    DEALINGS IN THE SOFTWARE.
*/

#include "PdfEditor.h"
#include "pdf-module.h"
#include "PdfException.h"

#include <cmath>
#include <functional>
#include <algorithm>
#include <cctype>
#include <map>

static void pdf_error(ExceptionSink* xsink, const char* msg) {
    xsink->raiseException("PDF-ERROR", "%s", msg);
}

static bool is_out_of_memory(const std::exception& e) {
    const PoDoFo::PdfError* pe = dynamic_cast<const PoDoFo::PdfError*>(&e);
    return pe && pe->GetCode() == PoDoFo::PdfErrorCode::OutOfMemory;
}

static void pdf_error(ExceptionSink* xsink, const std::exception& e) {
    pdf_raise(xsink, e, is_out_of_memory(e));
}

static void pdf_error(ExceptionSink* xsink, const std::string& msg) {
    xsink->raiseException("PDF-ERROR", "%s", msg.c_str());
}

// a failed allocation stays MEMORY-ALLOCATION-ERROR; any other error says that the font cannot be loaded
static void pdf_font_error(ExceptionSink* xsink, const std::exception& e) {
    if (is_out_of_memory(e) || dynamic_cast<const std::bad_alloc*>(&e)) {
        pdf_raise(xsink, e, true);
        return;
    }
    pdf_error(xsink, std::string("failed to load font: ") + e.what());
}

// Named colors mapping
static const std::map<std::string, std::tuple<double, double, double>> namedColors = {
    {"black", {0.0, 0.0, 0.0}},
    {"white", {1.0, 1.0, 1.0}},
    {"red", {1.0, 0.0, 0.0}},
    {"green", {0.0, 1.0, 0.0}},
    {"blue", {0.0, 0.0, 1.0}},
    {"yellow", {1.0, 1.0, 0.0}},
    {"cyan", {0.0, 1.0, 1.0}},
    {"magenta", {1.0, 0.0, 1.0}},
    {"gray", {0.5, 0.5, 0.5}},
    {"grey", {0.5, 0.5, 0.5}},
    {"lightgray", {0.75, 0.75, 0.75}},
    {"lightgrey", {0.75, 0.75, 0.75}},
    {"darkgray", {0.25, 0.25, 0.25}},
    {"darkgrey", {0.25, 0.25, 0.25}},
    {"orange", {1.0, 0.65, 0.0}},
    {"pink", {1.0, 0.75, 0.8}},
    {"purple", {0.5, 0.0, 0.5}},
    {"brown", {0.65, 0.16, 0.16}},
    {"navy", {0.0, 0.0, 0.5}},
    {"teal", {0.0, 0.5, 0.5}},
    {"olive", {0.5, 0.5, 0.0}},
    {"maroon", {0.5, 0.0, 0.0}},
};

// Helper to parse hex color
static bool parseHexColor(const std::string& hex, double& r, double& g, double& b) {
    std::string h = hex;
    // Remove leading #
    if (!h.empty() && h[0] == '#') {
        h = h.substr(1);
    }

    if (h.length() == 3) {
        // Short form #RGB
        r = std::stoi(h.substr(0, 1) + h.substr(0, 1), nullptr, 16) / 255.0;
        g = std::stoi(h.substr(1, 1) + h.substr(1, 1), nullptr, 16) / 255.0;
        b = std::stoi(h.substr(2, 1) + h.substr(2, 1), nullptr, 16) / 255.0;
        return true;
    } else if (h.length() == 6) {
        // Full form #RRGGBB
        r = std::stoi(h.substr(0, 2), nullptr, 16) / 255.0;
        g = std::stoi(h.substr(2, 2), nullptr, 16) / 255.0;
        b = std::stoi(h.substr(4, 2), nullptr, 16) / 255.0;
        return true;
    }
    return false;
}

QorePdfEditor::QorePdfEditor(const std::string& path, const std::string& password,
                             ExceptionSink* xsink) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("path", false, xsink)) {
        return;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(path.c_str(), QSEC_READ, xsink)) {
        return;
    }
    if (qore_check_cancel(xsink, "PDF editor load")) {
        return;
    }

    try {
        doc = std::make_unique<PoDoFo::PdfMemDocument>();
        if (password.empty()) {
            doc->Load(path);
        } else {
            doc->Load(path, password);
        }
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

QorePdfEditor::QorePdfEditor(const BinaryNode* data, const std::string& password,
                             ExceptionSink* xsink) {
    if (!data || data->size() == 0) {
        pdf_error(xsink, "binary data is empty");
        return;
    }
    if (qore_check_cancel(xsink, "PDF editor load from memory")) {
        return;
    }

    // the document reads its objects from the data later: the data is kept as long as the document
    binary_data = static_cast<BinaryNode*>(data->refSelf());
    try {
        doc = std::make_unique<PoDoFo::PdfMemDocument>();
        PoDoFo::bufferview buffer(
            reinterpret_cast<const char*>(binary_data->getPtr()),
            binary_data->size()
        );
        if (password.empty()) {
            doc->LoadFromBuffer(buffer);
        } else {
            doc->LoadFromBuffer(buffer, password);
        }
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

int QorePdfEditor::pageCount() const {
    if (!doc) {
        return 0;
    }
    return static_cast<int>(doc->GetPages().GetCount());
}

QoreHashNode* QorePdfEditor::getPageDimensions(int pageIndex, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return nullptr;
    }

    if (pageIndex < 0 || pageIndex >= pageCount()) {
        pdf_error(xsink, "page index out of range");
        return nullptr;
    }

    try {
        PoDoFo::PdfPage& page = doc->GetPages().GetPageAt(pageIndex);
        PoDoFo::Rect rect = page.GetRect();

        ReferenceHolder<QoreHashNode> result(new QoreHashNode(autoTypeInfo), xsink);
        result->setKeyValue("width", rect.Width, xsink);
        result->setKeyValue("height", rect.Height, xsink);
        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

PoDoFo::PdfColor QorePdfEditor::parseColor(const QoreHashNode* colorHash, ExceptionSink* xsink) {
    if (!colorHash) {
        return PoDoFo::PdfColor(0.0, 0.0, 0.0); // Default black
    }

    // Check for hex color
    QoreValue val = colorHash->getKeyValue("hex");
    if (val.getType() == NT_STRING) {
        QoreStringValueHelper str(val);
        std::string hex(str->c_str(), str->size());
        double r, g, b;
        if (parseHexColor(hex, r, g, b)) {
            return PoDoFo::PdfColor(r, g, b);
        }
        pdf_error(xsink, "invalid hex color format");
        return PoDoFo::PdfColor(0.0, 0.0, 0.0);
    }

    // Check for RGB values
    QoreValue rv = colorHash->getKeyValue("r");
    QoreValue gv = colorHash->getKeyValue("g");
    QoreValue bv = colorHash->getKeyValue("b");
    if (rv.getType() == NT_FLOAT || rv.getType() == NT_INT) {
        double r = rv.getAsFloat();
        double g = gv.getAsFloat();
        double b = bv.getAsFloat();
        return PoDoFo::PdfColor(
            std::max(0.0, std::min(1.0, r)),
            std::max(0.0, std::min(1.0, g)),
            std::max(0.0, std::min(1.0, b))
        );
    }

    // Check for grayscale
    val = colorHash->getKeyValue("gray");
    if (val.getType() == NT_FLOAT || val.getType() == NT_INT) {
        double gray = std::max(0.0, std::min(1.0, val.getAsFloat()));
        return PoDoFo::PdfColor(gray);
    }

    // Check for named color
    val = colorHash->getKeyValue("name");
    if (val.getType() == NT_STRING) {
        QoreStringValueHelper str(val);
        std::string name(str->c_str(), str->size());
        std::transform(name.begin(), name.end(), name.begin(), ::tolower);

        auto it = namedColors.find(name);
        if (it != namedColors.end()) {
            return PoDoFo::PdfColor(
                std::get<0>(it->second),
                std::get<1>(it->second),
                std::get<2>(it->second)
            );
        }
        pdf_error(xsink, "unknown color name: " + name);
    }

    return PoDoFo::PdfColor(0.0, 0.0, 0.0); // Default black
}

int QorePdfEditor::checkFontPath(const QoreHashNode* fontSpec, ExceptionSink* xsink) {
    if (!fontSpec) {
        return 0;
    }
    QoreValue val = fontSpec->getKeyValue("font_path");
    if (val.getType() != NT_STRING) {
        return 0;
    }
    // the font file is a path that the calling code gives: it is refused if that code is restricted from the file
    // system (the options of a module's own Program do not decide; module-pdf#8), also the code that a host-created
    // editor was lent to (module-pdf#12), and it is checked with the file-system policy of a sandbox that governs the
    // code; both before the document is changed
    if (pdf_check_caller_path("font_path", true, xsink)) {
        return -1;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh) {
        QoreStringValueHelper str(val);
        if (!smh->checkFilesystemAccess(str->c_str(), QSEC_READ, xsink)) {
            return -1;
        }
    }
    return 0;
}

PoDoFo::PdfFont& QorePdfEditor::getFont(const QoreHashNode* fontSpec, ExceptionSink* xsink) {
    PoDoFo::PdfFontCreateParams params;
    if (!embed_fonts) {
        params.Flags = params.Flags | PoDoFo::PdfFontCreateFlags::DontEmbed;
    }
    if (!subset_fonts) {
        params.Flags = params.Flags | PoDoFo::PdfFontCreateFlags::DontSubset;
    }
    if (prefer_non_cid) {
        params.Flags = params.Flags | PoDoFo::PdfFontCreateFlags::PreferNonCID;
    }

    // Default font
    PoDoFo::PdfStandard14FontType fontType = PoDoFo::PdfStandard14FontType::Helvetica;

    if (!fontSpec) {
        return doc->GetFonts().GetStandard14Font(fontType, params);
    }

    // Check for custom font path
    QoreValue val = fontSpec->getKeyValue("font_path");
    if (val.getType() == NT_STRING) {
        QoreStringValueHelper str(val);
        std::string fontPath(str->c_str(), str->size());
        try {
            return doc->GetFonts().GetOrCreateFont(fontPath, params);
        } catch (const std::exception& e) {
            pdf_font_error(xsink, e);
            return doc->GetFonts().GetStandard14Font(fontType, params);
        }
    }

    // a custom font given as data (module-pdf: read by the calling process for a child process with limits)
    val = fontSpec->getKeyValue("font_data");
    if (val.getType() == NT_BINARY) {
        const BinaryNode* b = val.get<const BinaryNode>();
        try {
            // the metrics are checked here: PdfFontManager::GetOrCreateFontFromBuffer() uses them without a check
            // (unlike GetOrCreateFont() with a path), and data that is not a font gives none
            PoDoFo::PdfFontMetricsConstPtr metrics = PoDoFo::PdfFontMetrics::CreateFromBuffer(
                PoDoFo::bufferview(static_cast<const char*>(b->getPtr()), b->size()));
            if (!metrics) {
                pdf_error(xsink, "failed to load font: invalid or unsupported font data");
                return doc->GetFonts().GetStandard14Font(fontType, params);
            }
            return doc->GetFonts().GetOrCreateFont(std::move(metrics), params);
        } catch (const std::exception& e) {
            pdf_font_error(xsink, e);
            return doc->GetFonts().GetStandard14Font(fontType, params);
        }
    }

    // Check for font family
    val = fontSpec->getKeyValue("family");
    if (val.getType() == NT_STRING) {
        QoreStringValueHelper str(val);
        std::string family(str->c_str(), str->size());
        std::transform(family.begin(), family.end(), family.begin(), ::tolower);

        bool bold = false;
        bool italic = false;

        QoreValue boldVal = fontSpec->getKeyValue("bold");
        if (boldVal.getType() == NT_BOOLEAN) {
            bold = boldVal.getAsBool();
        }
        QoreValue italicVal = fontSpec->getKeyValue("italic");
        if (italicVal.getType() == NT_BOOLEAN) {
            italic = italicVal.getAsBool();
        }

        // Map to Standard14 fonts
        if (family == "helvetica" || family == "arial" || family == "sans-serif") {
            if (bold && italic) {
                fontType = PoDoFo::PdfStandard14FontType::HelveticaBoldOblique;
            } else if (bold) {
                fontType = PoDoFo::PdfStandard14FontType::HelveticaBold;
            } else if (italic) {
                fontType = PoDoFo::PdfStandard14FontType::HelveticaOblique;
            } else {
                fontType = PoDoFo::PdfStandard14FontType::Helvetica;
            }
        } else if (family == "times" || family == "times-roman" || family == "serif") {
            if (bold && italic) {
                fontType = PoDoFo::PdfStandard14FontType::TimesBoldItalic;
            } else if (bold) {
                fontType = PoDoFo::PdfStandard14FontType::TimesBold;
            } else if (italic) {
                fontType = PoDoFo::PdfStandard14FontType::TimesItalic;
            } else {
                fontType = PoDoFo::PdfStandard14FontType::TimesRoman;
            }
        } else if (family == "courier" || family == "monospace") {
            if (bold && italic) {
                fontType = PoDoFo::PdfStandard14FontType::CourierBoldOblique;
            } else if (bold) {
                fontType = PoDoFo::PdfStandard14FontType::CourierBold;
            } else if (italic) {
                fontType = PoDoFo::PdfStandard14FontType::CourierOblique;
            } else {
                fontType = PoDoFo::PdfStandard14FontType::Courier;
            }
        } else if (family == "symbol") {
            fontType = PoDoFo::PdfStandard14FontType::Symbol;
        } else if (family == "zapfdingbats" || family == "dingbats") {
            fontType = PoDoFo::PdfStandard14FontType::ZapfDingbats;
        }
    }

    return doc->GetFonts().GetStandard14Font(fontType, params);
}

void QorePdfEditor::applyOpacity(PoDoFo::PdfPainter& painter, PoDoFo::PdfPage& page,
                                 double opacity) {
    if (opacity >= 1.0) {
        return; // No transparency needed
    }

    // Clamp opacity
    opacity = std::max(0.0, std::min(1.0, opacity));

    // Create an extended graphics state for transparency
    auto definition = std::make_shared<PoDoFo::PdfExtGStateDefinition>();
    definition->StrokingAlpha = opacity;
    definition->NonStrokingAlpha = opacity;

    auto extGState = doc->CreateExtGState(definition);
    painter.GraphicsState.SetExtGState(*extGState);
}

void QorePdfEditor::drawImageInternal(int pageIndex, PoDoFo::PdfImage& image,
                                      double x, double y, double width, double height,
                                      double rotation, double opacity, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (pageIndex < 0 || pageIndex >= pageCount()) {
        pdf_error(xsink, "page index out of range");
        return;
    }

    try {
        PoDoFo::PdfPage& page = doc->GetPages().GetPageAt(pageIndex);
        PoDoFo::PdfPainter painter;
        painter.SetCanvas(page);

        // Get image dimensions
        double imgWidth = image.GetWidth();
        double imgHeight = image.GetHeight();

        // Calculate target dimensions
        if (width <= 0 && height <= 0) {
            // Use original image size (pixels to points, assuming 72 DPI)
            width = imgWidth;
            height = imgHeight;
        } else if (width <= 0) {
            // Calculate width from height preserving aspect ratio
            width = (height / imgHeight) * imgWidth;
        } else if (height <= 0) {
            // Calculate height from width preserving aspect ratio
            height = (width / imgWidth) * imgHeight;
        }

        // Apply opacity
        applyOpacity(painter, page, opacity);

        // Handle rotation
        if (rotation != 0.0) {
            // Save graphics state
            painter.Save();

            // Move to center of image position
            double cx = x + width / 2.0;
            double cy = y + height / 2.0;

            // Convert rotation to radians
            double rad = rotation * M_PI / 180.0;
            double cosA = std::cos(rad);
            double sinA = std::sin(rad);

            // Apply rotation matrix around center
            PoDoFo::Matrix matrix(cosA, sinA, -sinA, cosA, cx - cx * cosA + cy * sinA,
                                  cy - cx * sinA - cy * cosA);
            painter.GraphicsState.ConcatenateTransformationMatrix(matrix);

            // Draw image
            painter.DrawImage(image, x, y, width / imgWidth, height / imgHeight);

            // Restore graphics state
            painter.Restore();
        } else {
            // Draw image without rotation
            painter.DrawImage(image, x, y, width / imgWidth, height / imgHeight);
        }

        painter.FinishDrawing();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::drawImage(int pageIndex, const std::string& imagePath,
                              double x, double y, double width, double height,
                              double rotation, double opacity, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("image_path", false, xsink)) {
        return;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(imagePath.c_str(), QSEC_READ, xsink)) {
        return;
    }
    if (qore_check_cancel(xsink, "PDF draw image")) {
        return;
    }

    try {
        auto image = doc->CreateImage();
        image->Load(imagePath);
        drawImageInternal(pageIndex, *image, x, y, width, height, rotation, opacity, xsink);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::drawImageFromData(int pageIndex, const BinaryNode* imageData,
                                      double x, double y, double width, double height,
                                      double rotation, double opacity, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (!imageData || imageData->size() == 0) {
        pdf_error(xsink, "image data is empty");
        return;
    }

    try {
        auto image = doc->CreateImage();
        PoDoFo::bufferview buffer(
            reinterpret_cast<const char*>(imageData->getPtr()),
            imageData->size()
        );
        image->LoadFromBuffer(buffer);
        drawImageInternal(pageIndex, *image, x, y, width, height, rotation, opacity, xsink);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

// Split before measuring or encoding. Keep empty lines and whitespace, including
// a trailing line break, and count a CRLF pair as a single break.
static std::vector<std::string> splitTextLines(const std::string& text) {
    std::vector<std::string> lines;
    size_t start = 0;
    while (true) {
        size_t end = text.find_first_of("\r\n", start);
        lines.push_back(text.substr(start, end - start));
        if (end == std::string::npos) {
            return lines;
        }
        start = end + 1;
        if (text[end] == '\r' && start < text.size() && text[start] == '\n') {
            ++start;
        }
    }
}

void QorePdfEditor::drawText(int pageIndex, const std::string& text,
                             double x, double y, const QoreHashNode* style,
                             double rotation, double opacity, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (pageIndex < 0 || pageIndex >= pageCount()) {
        pdf_error(xsink, "page index out of range");
        return;
    }

    if (text.empty()) {
        return; // Nothing to draw
    }

    // a font file that the caller gives is checked before the document is changed
    if (style) {
        QoreValue fontVal = style->getKeyValue("font");
        if (fontVal.getType() == NT_HASH && checkFontPath(fontVal.get<const QoreHashNode>(), xsink)) {
            return;
        }
    }

    try {
        PoDoFo::PdfPage& page = doc->GetPages().GetPageAt(pageIndex);
        PoDoFo::PdfPainter painter;
        painter.SetCanvas(page);

        // Get font specification from style
        const QoreHashNode* fontSpec = nullptr;
        double fontSize = 12.0;

        if (style) {
            QoreValue fontVal = style->getKeyValue("font");
            if (fontVal.getType() == NT_HASH) {
                fontSpec = fontVal.get<const QoreHashNode>();
                QoreValue sizeVal = fontSpec->getKeyValue("size");
                if (sizeVal.getType() == NT_FLOAT || sizeVal.getType() == NT_INT) {
                    fontSize = sizeVal.getAsFloat();
                }
            }
        }

        PoDoFo::PdfFont& font = getFont(fontSpec, xsink);
        if (*xsink) {
            return;
        }

        painter.TextState.SetFont(font, fontSize);

        // Set text color
        if (style) {
            QoreValue colorVal = style->getKeyValue("color");
            if (colorVal.getType() == NT_HASH) {
                PoDoFo::PdfColor color = parseColor(colorVal.get<const QoreHashNode>(), xsink);
                if (!*xsink) {
                    painter.GraphicsState.SetNonStrokingColor(color);
                }
            }

            // Check for stroke settings
            QoreValue renderModeVal = style->getKeyValue("render_mode");
            if (renderModeVal.getType() == NT_STRING) {
                QoreStringValueHelper str(renderModeVal);
                std::string mode(str->c_str(), str->size());
                if (mode == "stroke") {
                    painter.TextState.SetRenderingMode(PoDoFo::PdfTextRenderingMode::Stroke);
                } else if (mode == "fill_stroke") {
                    painter.TextState.SetRenderingMode(PoDoFo::PdfTextRenderingMode::FillStroke);
                }
            }

            QoreValue strokeColorVal = style->getKeyValue("stroke_color");
            if (strokeColorVal.getType() == NT_HASH) {
                PoDoFo::PdfColor strokeColor = parseColor(strokeColorVal.get<const QoreHashNode>(), xsink);
                if (!*xsink) {
                    painter.GraphicsState.SetStrokingColor(strokeColor);
                }
            }

            QoreValue strokeWidthVal = style->getKeyValue("stroke_width");
            if (strokeWidthVal.getType() == NT_FLOAT || strokeWidthVal.getType() == NT_INT) {
                painter.GraphicsState.SetLineWidth(strokeWidthVal.getAsFloat());
            }

            // Character spacing
            QoreValue charSpacingVal = style->getKeyValue("char_spacing");
            if (charSpacingVal.getType() == NT_FLOAT || charSpacingVal.getType() == NT_INT) {
                painter.TextState.SetCharSpacing(charSpacingVal.getAsFloat());
            }
        }

        // Apply opacity
        applyOpacity(painter, page, opacity);

        // Get text wrapping and line height parameters
        double maxWidth = 0.0;
        double maxHeight = 0.0;
        double lineHeight = 1.2;  // Default line height multiplier
        if (style) {
            QoreValue maxWidthVal = style->getKeyValue("max_width");
            if (maxWidthVal.getType() == NT_FLOAT || maxWidthVal.getType() == NT_INT) {
                maxWidth = maxWidthVal.getAsFloat();
            }
            QoreValue maxHeightVal = style->getKeyValue("max_height");
            if (maxHeightVal.getType() == NT_FLOAT || maxHeightVal.getType() == NT_INT) {
                maxHeight = maxHeightVal.getAsFloat();
            }
            QoreValue lineHeightVal = style->getKeyValue("line_height");
            if (lineHeightVal.getType() == NT_FLOAT || lineHeightVal.getType() == NT_INT) {
                lineHeight = lineHeightVal.getAsFloat();
            }
        }

        // Calculate text metrics
        double ascent = font.GetMetrics().GetAscent() * fontSize / 1000.0;
        double descent = font.GetMetrics().GetDescent() * fontSize / 1000.0;
        double lineSpacing = fontSize * lineHeight;

        // Get decoration flags
        bool underline = false;
        bool strikethrough = false;
        std::string align = "left";
        std::string valign = "top";
        if (style) {
            QoreValue underlineVal = style->getKeyValue("underline");
            if (underlineVal.getType() == NT_BOOLEAN) {
                underline = underlineVal.getAsBool();
            }
            QoreValue strikeVal = style->getKeyValue("strikethrough");
            if (strikeVal.getType() == NT_BOOLEAN) {
                strikethrough = strikeVal.getAsBool();
            }
            QoreValue alignVal = style->getKeyValue("align");
            if (alignVal.getType() == NT_STRING) {
                QoreStringValueHelper str(alignVal);
                align.assign(str->c_str(), str->size());
            }
            QoreValue valignVal = style->getKeyValue("valign");
            if (valignVal.getType() == NT_STRING) {
                QoreStringValueHelper str(valignVal);
                valign.assign(str->c_str(), str->size());
            }
        }

        auto lines = splitTextLines(text);
        if (maxWidth > 0) {
            std::vector<std::string> wrapped;
            for (const auto& line : lines) {
                auto parts = wrapText(line, font, fontSize, painter.TextState, maxWidth);
                wrapped.insert(wrapped.end(), parts.begin(), parts.end());
            }
            lines.swap(wrapped);
        }

        // Calculate total height for vertical alignment
        double totalHeight = lines.size() * lineSpacing;
        if (!lines.empty()) {
            totalHeight -= (lineSpacing - fontSize); // Last line doesn't need full spacing
        }

        // Apply vertical alignment offset
        double startY = y;
        if (valign == "middle") {
            startY = y + totalHeight / 2.0;
        } else if (valign == "bottom") {
            startY = y + totalHeight;
        }

        // Handle rotation
        if (rotation != 0.0) {
            painter.Save();

            // Convert rotation to radians
            double rad = rotation * M_PI / 180.0;
            double cosA = std::cos(rad);
            double sinA = std::sin(rad);

            // Apply rotation matrix around text position
            PoDoFo::Matrix matrix(cosA, sinA, -sinA, cosA, x - x * cosA + y * sinA,
                                  y - x * sinA - y * cosA);
            painter.GraphicsState.ConcatenateTransformationMatrix(matrix);
        }

        // Draw each line
        double currentY = startY;
        double heightUsed = 0.0;
        for (const auto& line : lines) {
            // Check max_height constraint
            if (maxHeight > 0 && heightUsed + fontSize > maxHeight) {
                break;
            }

            if (line.empty()) {
                currentY -= lineSpacing;
                heightUsed += lineSpacing;
                continue;
            }
            double lineWidth = font.GetStringLength(line, painter.TextState);

            // Apply horizontal alignment
            double drawX = x;
            if (align == "center") {
                drawX = x - lineWidth / 2.0;
            } else if (align == "right") {
                drawX = x - lineWidth;
            }

            painter.DrawText(line, drawX, currentY);

            // Draw underline if requested
            if (underline) {
                double lineY = currentY + descent - fontSize * 0.1;
                painter.DrawLine(drawX, lineY, drawX + lineWidth, lineY);
            }

            // Draw strikethrough if requested
            if (strikethrough) {
                double lineY = currentY + ascent * 0.35;
                painter.DrawLine(drawX, lineY, drawX + lineWidth, lineY);
            }

            currentY -= lineSpacing;  // PDF coordinates go upward
            heightUsed += lineSpacing;
        }

        if (rotation != 0.0) {
            painter.Restore();
        }

        painter.FinishDrawing();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::save(const std::string& path, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("path", false, xsink)) {
        return;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(path.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
        return;
    }
    if (qore_check_cancel(xsink, "PDF editor save")) {
        return;
    }

    try {
        doc->Save(path);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

BinaryNode* QorePdfEditor::saveToMemory(ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return nullptr;
    }

    try {
        PoDoFo::charbuff buffer;
        PoDoFo::BufferStreamDevice device(buffer);
        doc->Save(device);

        SimpleRefHolder<BinaryNode> result(new BinaryNode);
        result->append(buffer.data(), buffer.size());
        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

void QorePdfEditor::setFontOptions(const QoreHashNode* opts, ExceptionSink* xsink) {
    if (!opts) {
        return;
    }

    QoreValue val = opts->getKeyValue("embed");
    if (val.getType() == NT_BOOLEAN) {
        embed_fonts = val.getAsBool();
    }

    val = opts->getKeyValue("subset");
    if (val.getType() == NT_BOOLEAN) {
        subset_fonts = val.getAsBool();
    }

    val = opts->getKeyValue("prefer_non_cid");
    if (val.getType() == NT_BOOLEAN) {
        prefer_non_cid = val.getAsBool();
    }
}

QoreHashNode* QorePdfEditor::getImageDimensions(const std::string& path, ExceptionSink* xsink) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("path", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(path.c_str(), QSEC_READ, xsink)) {
        return nullptr;
    }

    try {
        // Create a temporary document to load the image
        PoDoFo::PdfMemDocument tempDoc;
        auto image = tempDoc.CreateImage();
        image->Load(path);

        ReferenceHolder<QoreHashNode> result(new QoreHashNode(autoTypeInfo), xsink);
        result->setKeyValue("width", static_cast<int64>(image->GetWidth()), xsink);
        result->setKeyValue("height", static_cast<int64>(image->GetHeight()), xsink);
        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreHashNode* QorePdfEditor::getImageDimensionsFromData(const BinaryNode* data,
                                                        ExceptionSink* xsink) {
    if (!data || data->size() == 0) {
        pdf_error(xsink, "image data is empty");
        return nullptr;
    }

    try {
        PoDoFo::PdfMemDocument tempDoc;
        auto image = tempDoc.CreateImage();
        PoDoFo::bufferview buffer(
            reinterpret_cast<const char*>(data->getPtr()),
            data->size()
        );
        image->LoadFromBuffer(buffer);

        ReferenceHolder<QoreHashNode> result(new QoreHashNode(autoTypeInfo), xsink);
        result->setKeyValue("width", static_cast<int64>(image->GetWidth()), xsink);
        result->setKeyValue("height", static_cast<int64>(image->GetHeight()), xsink);
        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

std::vector<std::string> QorePdfEditor::wrapText(const std::string& text, PoDoFo::PdfFont& font,
                                                  double fontSize, const PoDoFo::PdfTextState& state,
                                                  double maxWidth) {
    std::vector<std::string> lines;

    if (text.empty() || maxWidth <= 0) {
        lines.push_back(text);
        return lines;
    }

    std::string currentLine;
    std::string currentWord;

    for (size_t i = 0; i <= text.size(); ++i) {
        char c = (i < text.size()) ? text[i] : '\0';

        if (c == ' ' || c == '\0') {
            // End of word
            if (!currentWord.empty()) {
                std::string testLine = currentLine.empty() ? currentWord : (currentLine + " " + currentWord);
                double testWidth = font.GetStringLength(testLine, state);

                if (testWidth <= maxWidth) {
                    currentLine = testLine;
                } else {
                    // Word doesn't fit, start new line
                    if (!currentLine.empty()) {
                        lines.push_back(currentLine);
                    }
                    // Check if word itself is too long
                    double wordWidth = font.GetStringLength(currentWord, state);
                    if (wordWidth > maxWidth) {
                        // Break word character by character
                        std::string partialWord;
                        // Measure whole UTF-8 code points. A byte prefix is not valid font input.
                        for (size_t start = 0; start < currentWord.size();) {
                            size_t end = start + 1;
                            while (end < currentWord.size() && (currentWord[end] & 0xc0) == 0x80) {
                                ++end;
                            }
                            auto ch = currentWord.substr(start, end - start);
                            start = end;
                            std::string testPart = partialWord + ch;
                            if (font.GetStringLength(testPart, state) > maxWidth && !partialWord.empty()) {
                                lines.push_back(partialWord);
                                partialWord = ch;
                            } else {
                                partialWord = testPart;
                            }
                        }
                        currentLine = partialWord;
                    } else {
                        currentLine = currentWord;
                    }
                }
                currentWord.clear();
            }
        } else {
            currentWord += c;
        }
    }

    // Add remaining text
    if (!currentLine.empty() || lines.empty()) {
        lines.push_back(currentLine);
    }

    return lines;
}

// ========== Form Field Operations ==========

std::string QorePdfEditor::fieldTypeToString(PoDoFo::PdfFieldType type) {
    switch (type) {
        case PoDoFo::PdfFieldType::TextBox:
            return "text";
        case PoDoFo::PdfFieldType::CheckBox:
            return "checkbox";
        case PoDoFo::PdfFieldType::RadioButton:
            return "radio";
        case PoDoFo::PdfFieldType::ComboBox:
            return "combo";
        case PoDoFo::PdfFieldType::ListBox:
            return "list";
        case PoDoFo::PdfFieldType::PushButton:
            return "button";
        case PoDoFo::PdfFieldType::Signature:
            return "signature";
        default:
            return "unknown";
    }
}

PoDoFo::PdfFieldType QorePdfEditor::stringToFieldType(const std::string& type) {
    if (type == "text") {
        return PoDoFo::PdfFieldType::TextBox;
    } else if (type == "checkbox") {
        return PoDoFo::PdfFieldType::CheckBox;
    } else if (type == "radio") {
        return PoDoFo::PdfFieldType::RadioButton;
    } else if (type == "combo") {
        return PoDoFo::PdfFieldType::ComboBox;
    } else if (type == "list") {
        return PoDoFo::PdfFieldType::ListBox;
    } else if (type == "button") {
        return PoDoFo::PdfFieldType::PushButton;
    } else if (type == "signature") {
        return PoDoFo::PdfFieldType::Signature;
    }
    return PoDoFo::PdfFieldType::Unknown;
}

// PoDoFo's AcroForm entries and page annotations are separate wrappers, even
// when they share one PDF object. A field can also have several child widgets.
using FieldWidgets = std::map<PoDoFo::PdfReference, std::vector<PoDoFo::PdfAnnotation*>>;

static FieldWidgets collectFieldWidgets(PoDoFo::PdfMemDocument& doc) {
    FieldWidgets widgets;
    auto& pages = doc.GetPages();
    for (unsigned i = 0; i < pages.GetCount(); ++i) {
        for (auto* annot : pages.GetPageAt(i).GetAnnotations()) {
            if (!annot || annot->GetType() != PoDoFo::PdfAnnotationType::Widget) {
                continue;
            }
            auto& obj = annot->GetObject();
            auto* parent = obj.GetDictionary().FindKey("Parent");
            widgets[(parent ? *parent : obj).GetIndirectReference()].push_back(annot);
        }
    }
    return widgets;
}

// Value accessors in PoDoFo require a terminal field. For a field with
// several widgets the terminal field inherits the value from its parent.
static PoDoFo::PdfField* terminalField(PoDoFo::PdfField* field,
        const std::vector<PoDoFo::PdfAnnotation*>& placements) {
    if (!placements.empty() && field->GetObject().GetDictionary().HasKey("Kids")) {
        return &static_cast<PoDoFo::PdfAnnotationWidget*>(placements.front())->GetField();
    }
    return field;
}

QoreListNode* QorePdfEditor::getFormFields(ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return nullptr;
    }

    try {
        ReferenceHolder<QoreListNode> result(new QoreListNode(autoTypeInfo), xsink);

        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();

        auto widgets = collectFieldWidgets(*doc);
        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            ReferenceHolder<QoreHashNode> fieldInfo(new QoreHashNode(autoTypeInfo), xsink);

            // Get field name
            fieldInfo->setKeyValue("name", new QoreStringNode(field->GetFullName().c_str()), xsink);

            // Get field type
            PoDoFo::PdfFieldType fieldType = field->GetType();
            fieldInfo->setKeyValue("type", new QoreStringNode(fieldTypeToString(fieldType)), xsink);

            // Get read-only and required flags
            fieldInfo->setKeyValue("read_only", field->IsReadOnly(), xsink);
            fieldInfo->setKeyValue("required", field->IsRequired(), xsink);

            auto& placements = widgets[field->GetObject().GetIndirectReference()];
            field = terminalField(field, placements);
            // Get field value based on type
            switch (fieldType) {
                case PoDoFo::PdfFieldType::TextBox: {
                    auto* textBox = dynamic_cast<PoDoFo::PdfTextBox*>(field);
                    if (textBox) {
                        auto text = textBox->GetText();
                        if (text.has_value()) {
                            std::string_view sv = text.value().GetString();
                            fieldInfo->setKeyValue("value",
                                new QoreStringNode(std::string(sv).c_str()), xsink);
                        }
                        fieldInfo->setKeyValue("multiline", textBox->IsMultiLine(), xsink);
                        fieldInfo->setKeyValue("password", textBox->IsPasswordField(), xsink);
                        auto maxLen = textBox->GetMaxLen();
                        if (maxLen > 0) {
                            fieldInfo->setKeyValue("max_length", static_cast<int64>(maxLen), xsink);
                        }
                    }
                    break;
                }
                case PoDoFo::PdfFieldType::CheckBox: {
                    auto* checkBox = dynamic_cast<PoDoFo::PdfCheckBox*>(field);
                    if (checkBox) {
                        fieldInfo->setKeyValue("checked", checkBox->IsChecked(), xsink);
                    }
                    break;
                }
                case PoDoFo::PdfFieldType::ComboBox: {
                    auto* comboBox = dynamic_cast<PoDoFo::PdfComboBox*>(field);
                    if (comboBox) {
                        int selectedIndex = comboBox->GetSelectedIndex();
                        if (selectedIndex >= 0) {
                            fieldInfo->setKeyValue("selected_index", static_cast<int64>(selectedIndex), xsink);
                        }

                        // Get options
                        ReferenceHolder<QoreListNode> options(new QoreListNode(autoTypeInfo), xsink);
                        unsigned int count = comboBox->GetItemCount();
                        for (unsigned int i = 0; i < count; ++i) {
                            PoDoFo::PdfString item = comboBox->GetItem(i);
                            std::string_view sv = item.GetString();
                            options->push(new QoreStringNode(std::string(sv).c_str()), xsink);
                        }
                        fieldInfo->setKeyValue("options", options.release(), xsink);
                    }
                    break;
                }
                case PoDoFo::PdfFieldType::ListBox: {
                    auto* listBox = dynamic_cast<PoDoFo::PdfListBox*>(field);
                    if (listBox) {
                        int selectedIndex = listBox->GetSelectedIndex();
                        if (selectedIndex >= 0) {
                            fieldInfo->setKeyValue("selected_index", static_cast<int64>(selectedIndex), xsink);
                        }

                        // Get options
                        ReferenceHolder<QoreListNode> options(new QoreListNode(autoTypeInfo), xsink);
                        unsigned int count = listBox->GetItemCount();
                        for (unsigned int i = 0; i < count; ++i) {
                            PoDoFo::PdfString item = listBox->GetItem(i);
                            std::string_view sv = item.GetString();
                            options->push(new QoreStringNode(std::string(sv).c_str()), xsink);
                        }
                        fieldInfo->setKeyValue("options", options.release(), xsink);
                    }
                    break;
                }
                case PoDoFo::PdfFieldType::Signature: {
                    fieldInfo->setKeyValue("signed", false, xsink);
                    break;
                }
                default:
                    break;
            }

            if (!placements.empty()) {
                PoDoFo::Rect rect = placements.front()->GetRect();
                ReferenceHolder<QoreHashNode> rectInfo(new QoreHashNode(autoTypeInfo), xsink);
                rectInfo->setKeyValue("x", rect.X, xsink);
                rectInfo->setKeyValue("y", rect.Y, xsink);
                rectInfo->setKeyValue("width", rect.Width, xsink);
                rectInfo->setKeyValue("height", rect.Height, xsink);
                fieldInfo->setKeyValue("rect", rectInfo.release(), xsink);
            }

            result->push(fieldInfo.release(), xsink);
        }

        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreValue QorePdfEditor::getFormFieldValue(const std::string& fieldName, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return QoreValue();
    }

    try {
        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();

        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            if (field->GetFullName() == fieldName) {
                PoDoFo::PdfFieldType fieldType = field->GetType();

                switch (fieldType) {
                    case PoDoFo::PdfFieldType::TextBox: {
                        auto* textBox = dynamic_cast<PoDoFo::PdfTextBox*>(field);
                        if (textBox) {
                            auto text = textBox->GetText();
                            if (text.has_value()) {
                                std::string_view sv = text.value().GetString();
                                return new QoreStringNode(std::string(sv).c_str());
                            }
                        }
                        return QoreValue();
                    }
                    case PoDoFo::PdfFieldType::CheckBox: {
                        auto* checkBox = dynamic_cast<PoDoFo::PdfCheckBox*>(field);
                        if (checkBox) {
                            return checkBox->IsChecked();
                        }
                        return QoreValue();
                    }
                    case PoDoFo::PdfFieldType::ComboBox: {
                        auto* comboBox = dynamic_cast<PoDoFo::PdfComboBox*>(field);
                        if (comboBox) {
                            return static_cast<int64>(comboBox->GetSelectedIndex());
                        }
                        return QoreValue();
                    }
                    case PoDoFo::PdfFieldType::ListBox: {
                        auto* listBox = dynamic_cast<PoDoFo::PdfListBox*>(field);
                        if (listBox) {
                            return static_cast<int64>(listBox->GetSelectedIndex());
                        }
                        return QoreValue();
                    }
                    default:
                        return QoreValue();
                }
            }
        }

        pdf_error(xsink, "form field not found: " + fieldName);
        return QoreValue();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return QoreValue();
    }
}

void QorePdfEditor::setFormFieldValue(const std::string& fieldName, QoreValue value,
                                       ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    try {
        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();

        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            if (field->GetFullName() == fieldName) {
                PoDoFo::PdfFieldType fieldType = field->GetType();

                switch (fieldType) {
                    case PoDoFo::PdfFieldType::TextBox: {
                        auto* textBox = dynamic_cast<PoDoFo::PdfTextBox*>(field);
                        if (textBox) {
                            if (value.getType() == NT_STRING) {
                                QoreStringValueHelper str(value);
                                textBox->SetText(PoDoFo::PdfString(str->c_str()));
                            } else {
                                QoreStringValueHelper str(value);
                                textBox->SetText(PoDoFo::PdfString(str->c_str()));
                            }
                        }
                        return;
                    }
                    case PoDoFo::PdfFieldType::CheckBox: {
                        auto* checkBox = dynamic_cast<PoDoFo::PdfCheckBox*>(field);
                        if (checkBox) {
                            checkBox->SetChecked(value.getAsBool());
                        }
                        return;
                    }
                    case PoDoFo::PdfFieldType::ComboBox: {
                        auto* comboBox = dynamic_cast<PoDoFo::PdfComboBox*>(field);
                        if (comboBox) {
                            comboBox->SetSelectedIndex(static_cast<int>(value.getAsBigInt()));
                        }
                        return;
                    }
                    case PoDoFo::PdfFieldType::ListBox: {
                        auto* listBox = dynamic_cast<PoDoFo::PdfListBox*>(field);
                        if (listBox) {
                            listBox->SetSelectedIndex(static_cast<int>(value.getAsBigInt()));
                        }
                        return;
                    }
                    default:
                        pdf_error(xsink, "cannot set value on field type: " +
                                  fieldTypeToString(fieldType));
                        return;
                }
            }
        }

        pdf_error(xsink, "form field not found: " + fieldName);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::createFormField(const std::string& fieldName, const std::string& fieldType,
                                     int pageIndex, double x, double y, double width, double height,
                                     const QoreHashNode* options, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (pageIndex < 0 || pageIndex >= pageCount()) {
        pdf_error(xsink, "page index out of range");
        return;
    }

    try {
        PoDoFo::PdfPage& page = doc->GetPages().GetPageAt(pageIndex);
        PoDoFo::Rect rect(x, y, width, height);

        if (fieldType == "text") {
            auto& textBox = page.CreateField<PoDoFo::PdfTextBox>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("default_value");
                if (val.getType() == NT_STRING) {
                    QoreStringValueHelper str(val);
                    textBox.SetText(PoDoFo::PdfString(str->c_str()));
                }

                val = options->getKeyValue("max_length");
                if (val.getType() == NT_INT) {
                    textBox.SetMaxLen(static_cast<int64_t>(val.getAsBigInt()));
                }

                val = options->getKeyValue("multiline");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    textBox.SetMultiLine(true);
                }

                val = options->getKeyValue("password");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    textBox.SetPasswordField(true);
                }

                val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    textBox.SetReadOnly(true);
                }

                val = options->getKeyValue("required");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    textBox.SetRequired(true);
                }
            }
        } else if (fieldType == "checkbox") {
            auto& checkBox = page.CreateField<PoDoFo::PdfCheckBox>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("checked");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    checkBox.SetChecked(true);
                }

                val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    checkBox.SetReadOnly(true);
                }

                val = options->getKeyValue("required");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    checkBox.SetRequired(true);
                }
            }
        } else if (fieldType == "combo") {
            auto& comboBox = page.CreateField<PoDoFo::PdfComboBox>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("options");
                if (val.getType() == NT_LIST) {
                    const QoreListNode* list = val.get<const QoreListNode>();
                    ConstListIterator it(list);
                    while (it.next()) {
                        QoreValue item = it.getValue();
                        if (item.getType() == NT_STRING) {
                            QoreStringValueHelper str(item);
                            comboBox.InsertItem(PoDoFo::PdfString(str->c_str()));
                        }
                    }
                }

                val = options->getKeyValue("selected_index");
                if (val.getType() == NT_INT) {
                    comboBox.SetSelectedIndex(static_cast<int>(val.getAsBigInt()));
                }

                val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    comboBox.SetReadOnly(true);
                }

                val = options->getKeyValue("required");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    comboBox.SetRequired(true);
                }
            }
        } else if (fieldType == "list") {
            auto& listBox = page.CreateField<PoDoFo::PdfListBox>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("options");
                if (val.getType() == NT_LIST) {
                    const QoreListNode* list = val.get<const QoreListNode>();
                    ConstListIterator it(list);
                    while (it.next()) {
                        QoreValue item = it.getValue();
                        if (item.getType() == NT_STRING) {
                            QoreStringValueHelper str(item);
                            listBox.InsertItem(PoDoFo::PdfString(str->c_str()));
                        }
                    }
                }

                val = options->getKeyValue("selected_index");
                if (val.getType() == NT_INT) {
                    listBox.SetSelectedIndex(static_cast<int>(val.getAsBigInt()));
                }

                val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    listBox.SetReadOnly(true);
                }

                val = options->getKeyValue("required");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    listBox.SetRequired(true);
                }
            }
        } else if (fieldType == "button") {
            auto& pushButton = page.CreateField<PoDoFo::PdfPushButton>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("caption");
                if (val.getType() == NT_STRING) {
                    QoreStringValueHelper str(val);
                    pushButton.SetCaption(PoDoFo::PdfString(str->c_str()));
                }

                val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    pushButton.SetReadOnly(true);
                }
            }
        } else if (fieldType == "signature") {
            // Create a signature field
            auto& sigField = page.CreateField<PoDoFo::PdfSignature>(fieldName, rect);

            if (options) {
                QoreValue val = options->getKeyValue("read_only");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    sigField.SetReadOnly(true);
                }

                val = options->getKeyValue("required");
                if (val.getType() == NT_BOOLEAN && val.getAsBool()) {
                    sigField.SetRequired(true);
                }
            }
        } else {
            pdf_error(xsink, "unknown field type: " + fieldType);
        }
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::flattenFormFields(ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    try {
        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();
        auto widgets = collectFieldWidgets(*doc);
        std::vector<std::pair<PoDoFo::PdfPage*, PoDoFo::PdfReference>> flattened;
        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            auto& placements = widgets[field->GetObject().GetIndirectReference()];
            field = terminalField(field, placements);
            std::string value;
            bool checked = false;
            if (auto* box = dynamic_cast<PoDoFo::PdfTextBox*>(field)) {
                auto text = box->GetText();
                if (text.has_value() && !box->IsPasswordField()) {
                    value = text.value().GetString();
                }
            } else if (auto* box = dynamic_cast<PoDoFo::PdfCheckBox*>(field)) {
                checked = box->IsChecked();
            } else if (auto* choice = dynamic_cast<PoDoFo::PdChoiceField*>(field)) {
                int index = choice->GetSelectedIndex();
                if (index >= 0) {
                    auto label = choice->GetItemDisplayText(index);
                    if (label.has_value()) {
                        value = label.value().GetString();
                    }
                }
            }

            if (placements.empty() && (!value.empty() || checked)) {
                pdf_error(xsink, "cannot flatten a populated field without a page widget");
                return;
            }
            for (auto* widget : placements) {
                flattened.emplace_back(&widget->MustGetPage(), widget->GetObject().GetIndirectReference());
                if (value.empty() && !checked) {
                    continue;
                }
                auto rect = widget->GetRect();
                PoDoFo::PdfPainter painter;
                painter.SetCanvas(widget->MustGetPage());
                if (checked) {
                    painter.DrawLine(rect.X, rect.Y, rect.X + rect.Width, rect.Y + rect.Height);
                    painter.DrawLine(rect.X, rect.Y + rect.Height, rect.X + rect.Width, rect.Y);
                } else {
                    auto& font = doc->GetFonts().GetStandard14Font(PoDoFo::PdfStandard14FontType::Helvetica);
                    painter.TextState.SetFont(font, 10.0);
                    double y = rect.Y + rect.Height - 12;
                    for (const auto& line : splitTextLines(value)) {
                        if (!line.empty()) {
                            painter.DrawText(line, rect.X + 2, y);
                        }
                        y -= 12;
                    }
                }
                painter.FinishDrawing();
            }
        }

        // Keep the fields intact until every value has been painted.
        for (auto& [page, ref] : flattened) {
            page->GetAnnotations().RemoveAnnot(ref);
        }
        while (acroForm.GetFieldCount()) {
            acroForm.RemoveFieldAt(acroForm.GetFieldCount() - 1);
        }
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

// ========== Encryption Operations ==========

void QorePdfEditor::setEncryption(const std::string& userPassword, const std::string& ownerPassword,
                                   const QoreHashNode* permissions, const std::string& algorithm,
                                   ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (ownerPassword.empty()) {
        pdf_error(xsink, "owner password is required for encryption");
        return;
    }

    try {
        PoDoFo::PdfEncryptionAlgorithm algo = PoDoFo::PdfEncryptionAlgorithm::AESV3R6;
        int keyLength = 256;

        if (algorithm == "rc4-40") {
            algo = PoDoFo::PdfEncryptionAlgorithm::RC4V1;
            keyLength = 40;
        } else if (algorithm == "rc4-128") {
            algo = PoDoFo::PdfEncryptionAlgorithm::RC4V2;
            keyLength = 128;
        } else if (algorithm == "aes-128") {
            algo = PoDoFo::PdfEncryptionAlgorithm::AESV2;
            keyLength = 128;
        } else if (algorithm == "aes-256" || algorithm.empty()) {
            algo = PoDoFo::PdfEncryptionAlgorithm::AESV3R6;
            keyLength = 256;
        } else {
            pdf_error(xsink, "unknown encryption algorithm: " + algorithm +
                      " (valid: rc4-40, rc4-128, aes-128, aes-256)");
            return;
        }

        // Build permission flags - start with all permissions enabled (default)
        // Only disable permissions that are explicitly set to false
        PoDoFo::PdfPermissions permFlags =
            PoDoFo::PdfPermissions::Print |
            PoDoFo::PdfPermissions::Edit |
            PoDoFo::PdfPermissions::Copy |
            PoDoFo::PdfPermissions::EditNotes |
            PoDoFo::PdfPermissions::FillAndSign |
            PoDoFo::PdfPermissions::Accessible |
            PoDoFo::PdfPermissions::DocAssembly |
            PoDoFo::PdfPermissions::HighPrint;

        if (permissions) {
            // Helper lambda to check if permission should be disabled
            auto checkPerm = [&](const char* key, PoDoFo::PdfPermissions perm) {
                QoreValue val = permissions->getKeyValue(key);
                // Only disable if explicitly set to false (not if missing or null)
                if (!val.isNullOrNothing() && !val.getAsBool()) {
                    permFlags = permFlags & ~perm;
                }
            };

            checkPerm("print", PoDoFo::PdfPermissions::Print);
            checkPerm("edit", PoDoFo::PdfPermissions::Edit);
            checkPerm("copy", PoDoFo::PdfPermissions::Copy);
            checkPerm("edit_notes", PoDoFo::PdfPermissions::EditNotes);
            checkPerm("fill_and_sign", PoDoFo::PdfPermissions::FillAndSign);
            checkPerm("accessible", PoDoFo::PdfPermissions::Accessible);
            checkPerm("doc_assembly", PoDoFo::PdfPermissions::DocAssembly);
            checkPerm("high_print", PoDoFo::PdfPermissions::HighPrint);
        }

        // Set encryption using SetEncrypted which creates the encryption internally
        PoDoFo::PdfKeyLength keyLen = PoDoFo::PdfKeyLength::Unknown;
        if (keyLength == 40) {
            keyLen = PoDoFo::PdfKeyLength::L40;
        } else if (keyLength == 128) {
            keyLen = PoDoFo::PdfKeyLength::L128;
        } else if (keyLength == 256) {
            keyLen = PoDoFo::PdfKeyLength::L256;
        }
        doc->SetEncrypted(userPassword, ownerPassword, permFlags, algo, keyLen);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfEditor::removeEncryption(ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    try {
        // Pass nullptr to SetEncrypt to remove encryption
        // The document must have been loaded with the correct password
        doc->SetEncrypt(nullptr);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

bool QorePdfEditor::isEncrypted() const {
    if (!doc) {
        return false;
    }
    return doc->GetEncrypt() != nullptr;
}

QoreHashNode* QorePdfEditor::getEncryptionInfo(const std::string& path, const std::string& password,
                                                ExceptionSink* xsink) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("path", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(path.c_str(), QSEC_READ, xsink)) {
        return nullptr;
    }

    return getEncryptionInfoIntern([&path, &password] (PoDoFo::PdfMemDocument& tempDoc) {
        if (password.empty()) {
            tempDoc.Load(path);
        } else {
            tempDoc.Load(path, password);
        }
    }, xsink);
}

QoreHashNode* QorePdfEditor::getEncryptionInfoFromData(const BinaryNode* data, const std::string& password,
                                                        ExceptionSink* xsink) {
    if (!data || !data->size()) {
        pdf_error(xsink, "PDF data is required");
        return nullptr;
    }
    if (qore_check_cancel(xsink, "PDF encryption info")) {
        return nullptr;
    }
    // the document is read from memory: no file is written or read
    return getEncryptionInfoIntern([data, &password] (PoDoFo::PdfMemDocument& tempDoc) {
        PoDoFo::bufferview buffer(reinterpret_cast<const char*>(data->getPtr()), data->size());
        if (password.empty()) {
            tempDoc.LoadFromBuffer(buffer);
        } else {
            tempDoc.LoadFromBuffer(buffer, password);
        }
    }, xsink);
}

QoreHashNode* QorePdfEditor::getEncryptionInfoIntern(const std::function<void(PoDoFo::PdfMemDocument&)>& load,
                                                      ExceptionSink* xsink) {
    try {
        PoDoFo::PdfMemDocument tempDoc;
        bool encrypted = false;

        try {
            load(tempDoc);
        } catch (const PoDoFo::PdfError& e) {
            // Check if it's a password error
            if (e.GetCode() == PoDoFo::PdfErrorCode::InvalidPassword) {
                encrypted = true;
            } else {
                throw;
            }
        }

        ReferenceHolder<QoreHashNode> result(new QoreHashNode(autoTypeInfo), xsink);

        const PoDoFo::PdfEncrypt* encrypt = tempDoc.GetEncrypt();
        if (encrypt || encrypted) {
            result->setKeyValue("encrypted", true, xsink);

            if (encrypt) {
                PoDoFo::PdfEncryptionAlgorithm algo = encrypt->GetEncryptAlgorithm();
                std::string algoStr;
                int keyLen = 0;

                switch (algo) {
                    case PoDoFo::PdfEncryptionAlgorithm::RC4V1:
                        algoStr = "rc4-40";
                        keyLen = 40;
                        break;
                    case PoDoFo::PdfEncryptionAlgorithm::RC4V2:
                        algoStr = "rc4-128";
                        keyLen = 128;
                        break;
                    case PoDoFo::PdfEncryptionAlgorithm::AESV2:
                        algoStr = "aes-128";
                        keyLen = 128;
                        break;
                    case PoDoFo::PdfEncryptionAlgorithm::AESV3R6:
                        algoStr = "aes-256";
                        keyLen = 256;
                        break;
                    default:
                        algoStr = "unknown";
                }

                result->setKeyValue("algorithm", new QoreStringNode(algoStr), xsink);
                result->setKeyValue("key_length", static_cast<int64>(keyLen), xsink);

                // Get permissions
                ReferenceHolder<QoreHashNode> perms(new QoreHashNode(autoTypeInfo), xsink);
                PoDoFo::PdfPermissions permFlags = encrypt->GetPValue();

                perms->setKeyValue("print",
                    (permFlags & PoDoFo::PdfPermissions::Print) == PoDoFo::PdfPermissions::Print, xsink);
                perms->setKeyValue("edit",
                    (permFlags & PoDoFo::PdfPermissions::Edit) == PoDoFo::PdfPermissions::Edit, xsink);
                perms->setKeyValue("copy",
                    (permFlags & PoDoFo::PdfPermissions::Copy) == PoDoFo::PdfPermissions::Copy, xsink);
                perms->setKeyValue("edit_notes",
                    (permFlags & PoDoFo::PdfPermissions::EditNotes) == PoDoFo::PdfPermissions::EditNotes, xsink);
                perms->setKeyValue("fill_and_sign",
                    (permFlags & PoDoFo::PdfPermissions::FillAndSign) == PoDoFo::PdfPermissions::FillAndSign, xsink);
                perms->setKeyValue("accessible",
                    (permFlags & PoDoFo::PdfPermissions::Accessible) == PoDoFo::PdfPermissions::Accessible, xsink);
                perms->setKeyValue("doc_assembly",
                    (permFlags & PoDoFo::PdfPermissions::DocAssembly) == PoDoFo::PdfPermissions::DocAssembly, xsink);
                perms->setKeyValue("high_print",
                    (permFlags & PoDoFo::PdfPermissions::HighPrint) == PoDoFo::PdfPermissions::HighPrint, xsink);

                result->setKeyValue("permissions", perms.release(), xsink);
            }
        } else {
            result->setKeyValue("encrypted", false, xsink);
        }

        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

// ========== Digital Signature Operations ==========

void QorePdfEditor::createSignatureField(const std::string& fieldName, int pageIndex,
                                          double x, double y, double width, double height,
                                          const QoreHashNode* options, ExceptionSink* xsink) {
    // Use the form field creation method with type "signature"
    createFormField(fieldName, "signature", pageIndex, x, y, width, height, options, xsink);
}

void QorePdfEditor::signDocument(const std::string& fieldName, const BinaryNode* certificate,
                                  const BinaryNode* privateKey, const std::string& keyPassword,
                                  const QoreHashNode* options, ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return;
    }

    if (!certificate || certificate->size() == 0) {
        pdf_error(xsink, "certificate data is required");
        return;
    }

    if (!privateKey || privateKey->size() == 0) {
        pdf_error(xsink, "private key data is required");
        return;
    }

    try {
        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();

        // Find the signature field
        PoDoFo::PdfSignature* sigField = nullptr;
        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            if (field->GetFullName() == fieldName &&
                field->GetType() == PoDoFo::PdfFieldType::Signature) {
                sigField = dynamic_cast<PoDoFo::PdfSignature*>(field);
                break;
            }
        }

        if (!sigField) {
            pdf_error(xsink, "signature field not found: " + fieldName);
            return;
        }

        // Get signing options
        std::string reason;
        std::string location;
        std::string signerName;

        if (options) {
            QoreValue val = options->getKeyValue("reason");
            if (val.getType() == NT_STRING) {
                QoreStringValueHelper str(val);
                reason.assign(str->c_str(), str->size());
            }

            val = options->getKeyValue("location");
            if (val.getType() == NT_STRING) {
                QoreStringValueHelper str(val);
                location.assign(str->c_str(), str->size());
            }

            val = options->getKeyValue("signer_name");
            if (val.getType() == NT_STRING) {
                QoreStringValueHelper str(val);
                signerName.assign(str->c_str(), str->size());
            }
        }

        // Set signature information
        if (!reason.empty()) {
            sigField->SetSignatureReason(PoDoFo::PdfString(reason));
        }
        if (!location.empty()) {
            sigField->SetSignatureLocation(PoDoFo::PdfString(location));
        }
        if (!signerName.empty()) {
            sigField->SetSignerName(PoDoFo::PdfString(signerName));
        }

        // Note: Actual cryptographic signing requires OpenSSL integration
        // PoDoFo provides the structure, but the actual signature computation
        // needs to be done with OpenSSL or a similar library
        // For now, we set up the signature field metadata

        pdf_error(xsink, "digital signing requires OpenSSL integration - not fully implemented");
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

QoreListNode* QorePdfEditor::getSignatures(ExceptionSink* xsink) {
    if (!doc) {
        pdf_error(xsink, "document not loaded");
        return nullptr;
    }

    try {
        ReferenceHolder<QoreListNode> result(new QoreListNode(autoTypeInfo), xsink);

        PoDoFo::PdfAcroForm& acroForm = doc->GetOrCreateAcroForm();

        for (auto* field : acroForm) {
            if (!field) {
                continue;
            }
            if (field->GetType() == PoDoFo::PdfFieldType::Signature) {
                ReferenceHolder<QoreHashNode> sigInfo(new QoreHashNode(autoTypeInfo), xsink);

                sigInfo->setKeyValue("name", new QoreStringNode(field->GetFullName().c_str()), xsink);

                auto* sigField = dynamic_cast<PoDoFo::PdfSignature*>(field);
                if (!sigField) {
                    continue;
                }

                // Get signature details if available
                auto reason = sigField->GetSignatureReason();
                if (reason.has_value() && !reason.value().IsEmpty()) {
                    std::string_view sv = reason.value().GetString();
                    sigInfo->setKeyValue("reason", new QoreStringNode(std::string(sv).c_str()), xsink);
                }

                auto location = sigField->GetSignatureLocation();
                if (location.has_value() && !location.value().IsEmpty()) {
                    std::string_view sv = location.value().GetString();
                    sigInfo->setKeyValue("location", new QoreStringNode(std::string(sv).c_str()), xsink);
                }

                auto signerName = sigField->GetSignerName();
                if (signerName.has_value() && !signerName.value().IsEmpty()) {
                    std::string_view sv = signerName.value().GetString();
                    sigInfo->setKeyValue("signer_name", new QoreStringNode(std::string(sv).c_str()), xsink);
                }

                auto date = sigField->GetSignatureDate();
                if (date.has_value()) {
                    std::string_view dateStr = date.value().ToString().GetString();
                    sigInfo->setKeyValue("date", new QoreStringNode(std::string(dateStr).c_str()), xsink);
                }

                // Get rectangle from widget
                if (auto* widget = field->GetWidget()) {
                    PoDoFo::Rect rect = widget->GetRect();
                    ReferenceHolder<QoreHashNode> rectInfo(new QoreHashNode(autoTypeInfo), xsink);
                    rectInfo->setKeyValue("x", rect.X, xsink);
                    rectInfo->setKeyValue("y", rect.Y, xsink);
                    rectInfo->setKeyValue("width", rect.Width, xsink);
                    rectInfo->setKeyValue("height", rect.Height, xsink);
                    sigInfo->setKeyValue("rect", rectInfo.release(), xsink);
                }

                result->push(sigInfo.release(), xsink);
            }
        }

        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}
