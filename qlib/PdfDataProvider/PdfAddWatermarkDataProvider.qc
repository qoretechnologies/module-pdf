# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfAddWatermarkDataProvider class definition

/** PdfAddWatermarkDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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

#! Contains all public definitions in the PdfDataProvider module
public namespace PdfDataProvider {
#! Add watermark data provider - adds text or image watermarks to PDF pages
public class PdfAddWatermarkDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "add-watermark",
            "desc": "Add text or image watermarks to PDF pages",
            "type": "PdfAddWatermarkDataProvider",
            "supports_request": True,
        };

        # Default watermark settings
        const DefaultTextOpacity = 0.3;
        const DefaultTextRotation = -45.0;
        const DefaultFontSize = 48.0;
        const DefaultColor = <Qore::Pdf::PdfColor>{"gray": 0.7};
    }

    private {
        *hash<auto> opts;
    }

    constructor(*hash<auto> opts) {
        self.opts = opts;
    }

    string getName() {
        return ProviderInfo.name;
    }

    private hash<DataProviderInfo> getStaticInfoImpl() {
        return ProviderInfo;
    }

    private *AbstractDataProviderType getRequestTypeImpl() {
        return new PdfAddWatermarkRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfAddWatermarkResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request,
            ("input_path", "output_path", "watermark.image_path", "watermark.font.font_path"),
            ("location", "output_location"));

        PdfActionBase::validateOutputRequired(request);

        # the files and locations are read here, as the calling code may read them; the document is decoded and
        # encoded in a child process with limits (see PdfLimits)
        hash<auto> rv = PdfActionBase::runLimited("add-watermark", request, hash<auto> sub () {
            hash<auto> child_request = PdfActionBase::childRequest(request);
            if (child_request.watermark) {
                child_request.watermark = PdfActionBase::imageForChild(child_request.watermark);
                if (child_request.watermark.font) {
                    child_request.watermark.font = PdfActionBase::fontForChild(child_request.watermark.font);
                }
            }
            return child_request;
        });
        *binary data = remove rv.data;
        if (data) {
            rv += PdfActionBase::makeEditorOutputResponse(data, request);
        }
        return cast<hash<PdfAddWatermarkResponse>>(rv);
    }

    #! Runs the action on a request with data only; runs in the child process (see PdfLimits)
    static hash<auto> compute(hash<auto> request) {
        PdfAddWatermarkDataProvider provider();
        return provider.computeImpl(request);
    }

    #! Runs the action on a document given as data; runs in the child process (see PdfLimits)
    /** The document is returned as \c data in the result: the calling process writes it.
    */
    private hash<auto> computeImpl(hash<auto> req) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)


        if (!request.watermark) {
            throw "PDF-ERROR", "watermark specification is required";
        }

        # Validate watermark type
        string wm_type = request.watermark.type ?? PdfWatermarkType::Text;
        list<string> valid_types = (
            PdfWatermarkType::Text,
            PdfWatermarkType::Image,
        );
        if (!inlist(wm_type, valid_types)) {
            throw "PDF-ERROR", sprintf("invalid watermark type %y; allowed values: %y",
                wm_type, valid_types);
        }

        if (wm_type == PdfWatermarkType::Text) {
            if (!request.watermark.text) {
                throw "PDF-ERROR", "text is required for text watermarks";
            }
            PdfActionBase::validateFontSpec(request.watermark.font);
            PdfActionBase::validateColorSpec(request.watermark.color);
        } else {
            PdfActionBase::validateImageSpec(request.watermark);
        }

        # Validate watermark position
        if (request.watermark.position) {
            list<string> valid_positions = (
                PdfWatermarkPosition::Center,
                PdfWatermarkPosition::Tile,
            );
            if (!inlist(request.watermark.position, valid_positions)) {
                throw "PDF-ERROR", sprintf("invalid watermark position %y; allowed values: %y",
                    request.watermark.position, valid_positions);
            }
        }

        # Validate watermark layer
        if (request.watermark.layer) {
            list<string> valid_layers = (
                PdfWatermarkLayer::Foreground,
                PdfWatermarkLayer::Background,
            );
            if (!inlist(request.watermark.layer, valid_layers)) {
                throw "PDF-ERROR", sprintf("invalid watermark layer %y; allowed values: %y",
                    request.watermark.layer, valid_layers);
            }
        }

        @debug("adding watermark: input_path=%y location=%y has_data=%y type=%y",
            request.input_path, request.location, exists request.data, wm_type);

        # Load the document
        PdfEditor editor = PdfActionBase::loadEditor(request);
        int page_count = editor.pageCount();
        bool skip_page_errors = request.skip_page_errors ?? False;

        # Track modifications
        int pages_watermarked = 0;
        list<string> warnings = ();
        list<int> pages_to_modify = PdfActionBase::resolvePageSelection(request.page_selection, page_count,
            range(page_count), skip_page_errors, \warnings);

        # Check layer setting - background layer requires complex PDF manipulation
        # that is not yet fully implemented
        string layer = request.watermark.layer ?? PdfWatermarkLayer::Foreground;
        if (layer == PdfWatermarkLayer::Background) {
            push warnings, "Background layer watermarks are not fully supported; "
                "watermark will be drawn as foreground with reduced opacity";
        }

        # Process each page
        foreach int page_index in (pages_to_modify) {
            try {
                hash<auto> page_dims = editor.getPageDimensions(page_index);
                if (wm_type == PdfWatermarkType::Text) {
                    drawTextWatermark(editor, page_index, request.watermark, page_dims.width, page_dims.height);
                } else {
                    drawImageWatermark(editor, page_index, request.watermark, page_dims.width, page_dims.height);
                }
                pages_watermarked++;
            } catch (hash<ExceptionInfo> ex) {
                if (!skip_page_errors) {
                    rethrow;
                }
                push warnings, sprintf("Failed to add watermark on page %d: %s", page_index, ex.desc);
            }
        }

        # Save the document only if at least one page was watermarked
        hash<PdfAddWatermarkResponse> response();
        response.success = pages_watermarked > 0;
        if (pages_watermarked > 0) {
            response.data = editor.saveToMemory();
        }
        response.page_count = page_count;
        response.pages_watermarked = pages_watermarked;
        response.warnings = warnings ? warnings : NOTHING;

        @debug("watermarks added: pages_watermarked=%d warnings=%d", pages_watermarked, warnings.size());

        return response;
    }

    #! Get list of target pages based on page selection
    private list<int> getTargetPages(*hash<auto> selection, int page_count) {
        if (!selection) {
            return range(page_count);
        }

        if (selection.all) {
            return range(page_count);
        }

        if (selection.pages) {
            return selection.pages;
        }

        if (exists selection.from_page || exists selection.to_page) {
            int from_page = selection.from_page ?? 0;
            int to_page = selection.to_page ?? (page_count - 1);
            return range(from_page, to_page + 1);
        }

        return range(page_count);
    }

    #! Draw a text watermark on a page
    private drawTextWatermark(PdfEditor editor, int page_index, hash<auto> wm,
            float page_width, float page_height) {
        float opacity = wm.opacity ?? DefaultTextOpacity;
        float rotation = wm.rotation ?? DefaultTextRotation;
        string position = wm.position ?? PdfWatermarkPosition::Center;

        # Build text style
        hash<Qore::Pdf::PdfTextStyle> style();

        # Font
        hash<Qore::Pdf::PdfFontSpec> font();
        if (wm.font) {
            # a plain hash, as JSON, qdp or a Qorus action gives it, is converted (issue #9)
            font = cast<hash<Qore::Pdf::PdfFontSpec>>(wm.font);
        }
        if (!font.size) {
            font.size = DefaultFontSize;
        }
        style.font = font;

        # Color
        if (wm.color) {
            style.color = wm.color;
        } else {
            style.color = DefaultColor;
        }

        if (position == PdfWatermarkPosition::Tile) {
            # Tiled watermark
            float spacing_x = wm.tile_spacing_x ?? 200.0;
            float spacing_y = wm.tile_spacing_y ?? 200.0;

            for (float y = spacing_y / 2; y < page_height; y += spacing_y) {
                for (float x = spacing_x / 2; x < page_width; x += spacing_x) {
                    editor.drawText(page_index, wm.text, x, y, style, rotation, opacity);
                }
            }
        } else {
            # Centered watermark (default)
            float x = page_width / 2.0;
            float y = page_height / 2.0;
            editor.drawText(page_index, wm.text, x, y, style, rotation, opacity);
        }
    }

    #! Draw an image watermark on a page
    private drawImageWatermark(PdfEditor editor, int page_index, hash<auto> wm,
            float page_width, float page_height) {
        float opacity = wm.opacity ?? DefaultTextOpacity;
        float rotation = wm.rotation ?? 0.0;
        float scale = wm.scale ?? 1.0;
        string position = wm.position ?? PdfWatermarkPosition::Center;

        # Get image dimensions
        hash<auto> img_dims;
        if (wm.image_path) {
            img_dims = PdfEditor::getImageDimensions(wm.image_path);
        } else {
            img_dims = PdfEditor::getImageDimensionsFromData(wm.image_data);
        }

        float width = img_dims.width * scale;
        float height = img_dims.height * scale;

        if (position == PdfWatermarkPosition::Tile) {
            # Tiled watermark
            float spacing_x = wm.tile_spacing_x ?? (width + 50.0);
            float spacing_y = wm.tile_spacing_y ?? (height + 50.0);

            for (float y = 0.0; y < page_height; y += spacing_y) {
                for (float x = 0.0; x < page_width; x += spacing_x) {
                    if (wm.image_path) {
                        editor.drawImage(page_index, wm.image_path, x, y, width, height, rotation, opacity);
                    } else {
                        editor.drawImageFromData(page_index, wm.image_data, x, y, width, height, rotation, opacity);
                    }
                }
            }
        } else {
            # Centered watermark (default)
            float x = (page_width - width) / 2.0;
            float y = (page_height - height) / 2.0;

            if (wm.image_path) {
                editor.drawImage(page_index, wm.image_path, x, y, width, height, rotation, opacity);
            } else {
                editor.drawImageFromData(page_index, wm.image_data, x, y, width, height, rotation, opacity);
            }
        }
    }
}
}
