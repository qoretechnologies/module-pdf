# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfRenderPageDataProvider class definition

/** PdfRenderPageDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! Render page data provider
public class PdfRenderPageDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "page",
            "desc": "Render a PDF page using PDFium",
            "type": "PdfRenderPageDataProvider",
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
        return new PdfRenderPageRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfRenderPageResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request, ("input_path", "output_path"), ("location",));

        if (!PdfRenderer::isAvailable()) {
            throw "PDF-ERROR", "PDFium support is not available";
        }

        if (request.page_index < 0) {
            throw "PDF-ERROR", "page_index must be non-negative";
        }

        int dpi = getDpi(request);

        @debug("rendering page: input_path=%y location=%y has_data=%y page=%d dpi=%d",
            request.input_path, request.location, exists request.data, request.page_index, dpi);

        # the document is decoded and rendered in a child process with limits (see PdfLimits)
        hash<auto> result = PdfActionBase::runLimited("render-page", request, hash<auto> sub () {
            # data are taken before a location, as before (see PdfActionBase::inputData())
            hash<auto> child_request = PdfActionBase::childRequest(request, "location", True);
            child_request.dpi = dpi;
            return child_request;
        });

        *string output_path = request.output_path;
        if (output_path.val()) {
            File file = new File();
            file.open(output_path, O_CREAT | O_WRONLY | O_TRUNC, 0644);
            file.write(result.data);
            file.close();
        }

        hash<PdfRenderPageResponse> response();
        response.width = result.width;
        response.height = result.height;
        response.stride = result.stride;
        response.format = result.format;
        if (output_path.val()) {
            response.output_path = output_path;
            response.size = hstat(output_path).size;
        } else {
            response.data = result.data;
            response.size = result.data.size();
        }

        @debug("page rendered: %dx%d size=%d", response.width, response.height, response.size);

        return response;
    }

    #! Renders a page of a document given as data; runs in the child process (see PdfLimits)
    static hash<auto> compute(hash<auto> request) {
        return PdfRenderer::renderPageFromData(PdfActionBase::getRendererData(request), request.page_index,
            getDpi(request), PdfLimits::MaxPixels);
    }

    #! Returns the resolution of a request, which is checked before the child is started and in the child
    private:internal static int getDpi(hash<auto> request) {
        int dpi = request.dpi ? request.dpi : 150;
        if (dpi <= 0) {
            throw "PDF-ERROR", "dpi must be positive";
        }
        if (dpi > PdfLimits::MaxDpi) {
            PdfLimits::refuse(PdfLimits::ReasonTooLarge, sprintf("dpi %d exceeds the limit of %d", dpi,
                PdfLimits::MaxDpi));
        }
        return dpi;
    }
}
}
