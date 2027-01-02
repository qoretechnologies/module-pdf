# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfListFormFieldsDataProvider class definition

/** PdfListFormFieldsDataProvider.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! List all form fields in a PDF document
/**
    This data provider returns detailed information about all form fields in a PDF document.

    For each field, returns:
    - name: Full hierarchical field name
    - type: Field type (text, checkbox, combo, list, radio, button, signature)
    - value: Current value (if applicable)
    - read_only, required: Field flags
    - page: Page index where the field appears
    - rect: Bounding rectangle coordinates

    @par Example:
    @code{.py}
    hash<auto> response = dp.doRequest(<PdfListFormFieldsRequest>{
        "input_path": "form.pdf",
    });
    foreach hash<auto> field in (response.fields) {
        printf("Field: %s (type: %s)\n", field.name, field.type);
    }
    @endcode

    @see PdfFormFieldTypes for allowed field type values
*/
public class PdfListFormFieldsDataProvider inherits AbstractDataProvider {
    public {
        const ProviderInfo = <DataProviderInfo>{
            "name": "list-form-fields",
            "desc": "List all form fields in a PDF document with their properties and current values",
            "type": "PdfListFormFieldsDataProvider",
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
        return new PdfListFormFieldsRequestDataType();
    }

    private *AbstractDataProviderType getResponseTypeImpl() {
        return AbstractDataProviderType::get(new Type("hash<PdfListFormFieldsResponse>"));
    }

    private auto doRequestImpl(auto req, *hash<auto> request_options) {
        hash<auto> request = req;
        # the paths and locations in the request are the caller's input, also for the code that a host-created
        # provider was lent to: refused before anything is read or written if that code is restricted (issue #8)
        PdfActionBase::checkCallerPaths(request, ("input_path",), ("location",));

        @debug("listing form fields: input_path=%y location=%y has_data=%y",
            request.input_path, request.location, exists request.data);

        # the document is decoded in a child process with limits (see PdfLimits)
        list<hash<auto>> fields = PdfActionBase::runLimited("list-form-fields", request, hash<auto> sub () {
            return PdfActionBase::childRequest(request);
        });

        hash<PdfListFormFieldsResponse> response();
        response.success = True;
        response.fields = fields;
        response.field_count = fields.size();

        @debug("form fields listed: count=%d", response.field_count);

        return response;
    }

    #! Returns the form fields of a document given as data; runs in the child process (see PdfLimits)
    static list<hash<auto>> compute(hash<auto> request) {
        return PdfActionBase::loadEditor(request).getFormFields();
    }
}
}
