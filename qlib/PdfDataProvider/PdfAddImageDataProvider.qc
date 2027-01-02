# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfAddImageDataProvider class definition

/** PdfAddImageDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! Add image data provider - adds images to PDF pages
public class PdfAddImageDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "add-image",
            "desc": "Add images to PDF pages",
            "type": "PdfAddImageDataProvider",
            "supports_request": True,
        };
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
        return new PdfAddImageRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfAddImageResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request,
            ("input_path", "output_path", "image.image_path", "placements[].image_path"),
            ("location", "output_location"));

        PdfActionBase::validateOutputRequired(request);

        # the files and locations are read here, as the calling code may read them; the document is decoded and
        # encoded in a child process with limits (see PdfLimits)
        hash<auto> rv = PdfActionBase::runLimited("add-image", request, hash<auto> sub () {
            hash<auto> child_request = PdfActionBase::childRequest(request);
            if (child_request.image) {
                child_request.image = PdfActionBase::imageForChild(child_request.image);
            }
            if (child_request.placements) {
                child_request.placements = map PdfActionBase::imageForChild($1), child_request.placements;
            }
            return child_request;
        });
        *binary data = remove rv.data;
        if (data) {
            rv += PdfActionBase::makeEditorOutputResponse(data, request);
        }
        return cast<hash<PdfAddImageResponse>>(rv);
    }

    #! Runs the action on a request with data only; runs in the child process (see PdfLimits)
    static hash<auto> compute(hash<auto> request) {
        PdfAddImageDataProvider provider();
        return provider.computeImpl(request);
    }

    #! Runs the action on a document given as data; runs in the child process (see PdfLimits)
    /** The document is returned as \c data in the result: the calling process writes it.
    */
    private hash<auto> computeImpl(hash<auto> req) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)


        @debug("adding images: input_path=%y location=%y has_data=%y",
            request.input_path, request.location, exists request.data);

        # Get image placements
        list<hash<auto>> placements = ();
        if (request.image) {
            push placements, request.image;
        }
        if (request.placements) {
            placements += request.placements;
        }

        if (!placements) {
            throw "PDF-ERROR", "either image or placements must be specified";
        }

        # Validate all placements (missing, unreadable, or damaged images and positions) before modifying any page
        foreach hash<auto> placement in (placements) {
            PdfActionBase::validateImageSpec(placement);
            PdfActionBase::validatePosition(placement.position);
        }

        # Load the document
        PdfEditor editor = PdfActionBase::loadEditor(request);
        int page_count = editor.pageCount();
        bool skip_page_errors = request.skip_page_errors ?? False;

        # Track modifications
        int images_added = 0;
        hash<string, bool> modified_pages;
        list<string> warnings = ();

        # Determine and validate target pages before modifying any page
        list<int> pages_to_modify = PdfActionBase::resolvePageSelection(request.page_selection, page_count, (0,),
            skip_page_errors, \warnings);

        # Process each page
        foreach int page_index in (pages_to_modify) {
            foreach hash<auto> placement in (placements) {
                try {
                    hash<auto> page_dims = editor.getPageDimensions(page_index);
                    drawImageOnPage(editor, page_index, placement, page_dims.width, page_dims.height);
                    images_added++;
                    modified_pages{page_index.toString()} = True;
                } catch (hash<ExceptionInfo> ex) {
                    if (!skip_page_errors) {
                        rethrow;
                    }
                    push warnings, sprintf("Failed to draw image on page %d: %s", page_index, ex.desc);
                }
            }
        }

        # Save the document only if at least one image was drawn
        hash<PdfAddImageResponse> response();
        response.success = images_added > 0;
        if (images_added > 0) {
            response.data = editor.saveToMemory();
        }
        response.page_count = page_count;
        response.pages_modified = modified_pages.size();
        response.images_added = images_added;
        response.warnings = warnings ? warnings : NOTHING;

        @debug("images added: count=%d pages_modified=%d", images_added, response.pages_modified);

        return response;
    }

    #! Get list of target pages based on page selection
    private list<int> getTargetPages(*hash<auto> selection, int page_count) {
        if (!selection) {
            # Default: first page
            return (0,);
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

        # Default: first page
        return (0,);
    }

    #! Convert position to PDF coordinates (bottom-left origin)
    private hash<auto> convertPosition(*hash<auto> pos, float page_width, float page_height,
            float obj_width = 0.0, float obj_height = 0.0) {
        # Default to top-left (0, 0) if position not provided
        if (!pos) {
            # Convert top-left origin to bottom-left (PDF native)
            return {"x": 0.0, "y": page_height - obj_height};
        }

        float x = pos.x ?? 0.0;
        float y = pos.y ?? 0.0;

        # Validate position_mode if specified
        if (pos.position_mode) {
            list<string> valid_modes = (
                PdfPositionMode::Absolute,
                PdfPositionMode::Percentage,
            );
            if (!inlist(pos.position_mode, valid_modes)) {
                throw "PDF-ERROR", sprintf("invalid position_mode %y; allowed values: %y",
                    pos.position_mode, valid_modes);
            }
        }

        # Handle percentage mode
        if (pos.position_mode == PdfPositionMode::Percentage) {
            x = (x / 100.0) * page_width;
            y = (y / 100.0) * page_height;
        }

        # Validate preset if specified
        if (pos.preset) {
            list<string> valid_presets = (
                PdfPresetPosition::Center,
                PdfPresetPosition::TopLeft,
                PdfPresetPosition::TopRight,
                PdfPresetPosition::BottomLeft,
                PdfPresetPosition::BottomRight,
                PdfPresetPosition::TopCenter,
                PdfPresetPosition::BottomCenter,
            );
            if (!inlist(pos.preset, valid_presets)) {
                throw "PDF-ERROR", sprintf("invalid preset position %y; allowed values: %y",
                    pos.preset, valid_presets);
            }

            # Handle preset positions
            switch (pos.preset) {
                case PdfPresetPosition::Center:
                    x = (page_width - obj_width) / 2.0;
                    y = (page_height - obj_height) / 2.0;
                    return {"x": x, "y": y};
                case PdfPresetPosition::TopLeft:
                    x = 0.0;
                    y = page_height - obj_height;
                    return {"x": x, "y": y};
                case PdfPresetPosition::TopRight:
                    x = page_width - obj_width;
                    y = page_height - obj_height;
                    return {"x": x, "y": y};
                case PdfPresetPosition::BottomLeft:
                    x = 0.0;
                    y = 0.0;
                    return {"x": x, "y": y};
                case PdfPresetPosition::BottomRight:
                    x = page_width - obj_width;
                    y = 0.0;
                    return {"x": x, "y": y};
                case PdfPresetPosition::TopCenter:
                    x = (page_width - obj_width) / 2.0;
                    y = page_height - obj_height;
                    return {"x": x, "y": y};
                case PdfPresetPosition::BottomCenter:
                    x = (page_width - obj_width) / 2.0;
                    y = 0.0;
                    return {"x": x, "y": y};
            }
        }

        # Validate origin if specified
        string origin = pos.origin ?? PdfPositionOrigin::TopLeft;
        list<string> valid_origins = (
            PdfPositionOrigin::TopLeft,
            PdfPositionOrigin::BottomLeft,
        );
        if (!inlist(origin, valid_origins)) {
            throw "PDF-ERROR", sprintf("invalid origin %y; allowed values: %y",
                origin, valid_origins);
        }

        # Convert top-left origin (default) to bottom-left (PDF native)
        if (origin == PdfPositionOrigin::TopLeft) {
            y = page_height - y - obj_height;
        }

        return {"x": x, "y": y};
    }

    #! Draw an image on a page
    private drawImageOnPage(PdfEditor editor, int page_index, hash<auto> placement,
            float page_width, float page_height) {
        # Get image dimensions
        hash<auto> img_dims;
        if (placement.image_path) {
            img_dims = PdfEditor::getImageDimensions(placement.image_path);
        } else if (placement.image_data) {
            img_dims = PdfEditor::getImageDimensionsFromData(placement.image_data);
        } else {
            throw "PDF-ERROR", "either image_path or image_data must be specified";
        }

        # Calculate target dimensions
        float width = placement.width ?? 0.0;
        float height = placement.height ?? 0.0;
        float scale = placement.scale ?? 1.0;
        bool preserve_aspect = placement.preserve_aspect_ratio ?? True;

        if (width <= 0 && height <= 0) {
            # Use original size scaled
            width = img_dims.width * scale;
            height = img_dims.height * scale;
        } else if (width <= 0 && preserve_aspect) {
            width = (height / img_dims.height) * img_dims.width;
        } else if (height <= 0 && preserve_aspect) {
            height = (width / img_dims.width) * img_dims.height;
        }

        # Apply scale to explicit dimensions
        if (placement.width > 0 || placement.height > 0) {
            width *= scale;
            height *= scale;
        }

        # Convert position
        hash<auto> pos = convertPosition(placement.position, page_width, page_height, width, height);

        # Draw the image
        float rotation = placement.rotation ?? 0.0;
        float opacity = placement.opacity ?? 1.0;

        if (placement.image_path) {
            editor.drawImage(page_index, placement.image_path, pos.x, pos.y, width, height,
                rotation, opacity);
        } else {
            editor.drawImageFromData(page_index, placement.image_data, pos.x, pos.y, width, height,
                rotation, opacity);
        }
    }
}
}
