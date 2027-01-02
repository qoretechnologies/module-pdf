# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfMergeDocumentDataProvider class definition

/** PdfMergeDocumentDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! Merge documents data provider
public class PdfMergeDocumentDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "merge",
            "desc": "Merge multiple PDFs into a single document",
            "type": "PdfMergeDocumentDataProvider",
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
        return new PdfMergeDocumentRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfMergeDocumentResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request, ("inputs[]", "output_path"), ("output_location",));

        if (!request.inputs || request.inputs.size() == 0) {
            throw "PDF-ERROR", "inputs must contain at least one PDF";
        }

        @debug("merging documents: inputs=%d output_path=%y output_location=%y",
            request.inputs.size(), request.output_path, request.output_location);

        # the input files are read here, and merged in a child process with limits (see PdfLimits)
        # their sizes are counted together first, and they are read before the operation waits for a place
        hash<auto> rv = PdfActionBase::runLimited("merge", request, hash<auto> sub () {
            list<binary> inputs = ();
            foreach string path in (request.inputs) {
                push inputs, PdfActionBase::readInputFile(path);
            }
            return {"inputs": inputs, "password": request.password};
        });

        hash<auto> output = PdfActionBase::makeOutputResponse(rv.data, request);

        hash<PdfMergeDocumentResponse> response();
        response.success = True;
        response += output;
        response.page_count = rv.page_count;
        response.warnings = rv.warnings;

        @debug("documents merged: pages=%d", response.page_count);

        return response;
    }

    #! Merges documents given as data; runs in the child process (see PdfLimits)
    static hash<auto> compute(hash<auto> request) {
        PdfDocument merged = PdfDocument::mergeData(request.inputs, request.password);
        return {
            "data": merged.toData(),
            "page_count": merged.pageCount(),
            "warnings": merged.getWarnings(),
        };
    }
}
}
