# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfDocumentInfoDataProvider class definition

/** PdfDocumentInfoDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! Document info data provider
public class PdfDocumentInfoDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "info",
            "desc": "Get PDF metadata and page count",
            "type": "PdfDocumentInfoDataProvider",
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
        return new PdfDocumentInfoRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfDocumentInfoResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request, ("input_path",), ("location",));

        @debug("getting document info: input_path=%y location=%y has_data=%y",
            request.input_path, request.location, exists request.data);

        # the document is decoded in a child process with limits (see PdfLimits)
        hash<auto> rv = PdfActionBase::runLimited("document-info", request, hash<auto> sub () {
            return PdfActionBase::childRequest(request);
        });

        hash<PdfDocumentInfoResponse> response();
        response.page_count = rv.page_count;
        response.metadata = rv.metadata;
        response.warnings = rv.warnings;

        @debug("document info retrieved: pages=%d", response.page_count);

        return response;
    }

    #! Returns the information of a document given as data; runs in the child process (see PdfLimits)
    static hash<auto> compute(hash<auto> request) {
        PdfDocument doc = PdfActionBase::loadDocument(request);
        return {
            "page_count": doc.pageCount(),
            "metadata": doc.metadata(),
            "warnings": doc.getWarnings(),
        };
    }
}
}
