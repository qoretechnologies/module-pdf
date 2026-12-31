/* -*- mode: c++; indent-tabs-mode: nil -*- */
/** @file pdf-module.cpp pdf module implementation */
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

#include "pdf-module.h"
#include "QC_PdfDocument.h"
#include "QC_PdfReader.h"
#include "QC_PdfWriter.h"
#include "QC_PdfRenderer.h"
#include "QC_PdfPage.h"
#include "QC_PdfEditor.h"

static void pdf_module_init(QoreModuleInitContext& ctx, ExceptionSink& xsink);
static void pdf_module_ns_init(QoreNamespace* rns, QoreNamespace* qns, ExceptionSink& xsink);
static void pdf_module_delete();

// the module's namespace; purged when the module is deleted (see QoreModuleInfo::ns)
QoreNamespace PdfNs("Qore::Pdf");

extern "C" DLLEXPORT void pdf_qore_module_desc(QoreModuleInfo& mod_info) {
    mod_info.name = "pdf";
    mod_info.version = PACKAGE_VERSION;
    mod_info.desc = "Qore PDF module";
    mod_info.author = "Qore Technologies, s.r.o.";
    mod_info.url = "https://github.com/qoretechnologies/module-pdf";
    mod_info.api_major = QORE_MODULE_API_MAJOR;
    mod_info.api_minor = QORE_MODULE_API_MINOR;
    mod_info.init = pdf_module_init;
    mod_info.ns_init = pdf_module_ns_init;
    mod_info.del = pdf_module_delete;
#ifdef QORE_HAS_MODULE_NS_PURGE
    // the namespace is purged when the module is deleted, before the types are freed (see QoreModuleInfo::ns)
    mod_info.ns = &PdfNs;
#endif
    mod_info.license = QL_MIT;
    mod_info.license_str = "MIT";
}

const TypedHashDecl* hashdeclPdfMetadata = nullptr;
const TypedHashDecl* hashdeclPdfRenderResult = nullptr;
const TypedHashDecl* hashdeclPdfFontOptions = nullptr;
const TypedHashDecl* hashdeclPdfPosition = nullptr;
const TypedHashDecl* hashdeclPdfColor = nullptr;
const TypedHashDecl* hashdeclPdfTextStyle = nullptr;
const TypedHashDecl* hashdeclPdfFontSpec = nullptr;

static void pdf_module_init(QoreModuleInitContext& ctx, ExceptionSink& xsink) {
    hashdeclPdfMetadata = init_hashdecl_PdfMetadata(PdfNs);
    hashdeclPdfRenderResult = init_hashdecl_PdfRenderResult(PdfNs);
    hashdeclPdfFontOptions = init_hashdecl_PdfFontOptions(PdfNs);
    hashdeclPdfFontSpec = init_hashdecl_PdfFontSpec(PdfNs);
    hashdeclPdfPosition = init_hashdecl_PdfPosition(PdfNs);
    hashdeclPdfColor = init_hashdecl_PdfColor(PdfNs);
    hashdeclPdfTextStyle = init_hashdecl_PdfTextStyle(PdfNs);

    PdfNs.addSystemClass(initPdfDocumentClass(PdfNs));
    PdfNs.addSystemClass(initPdfPageClass(PdfNs));
    PdfNs.addSystemClass(initPdfReaderClass(PdfNs));
    PdfNs.addSystemClass(initPdfWriterClass(PdfNs));
    PdfNs.addSystemClass(initPdfRendererClass(PdfNs));
    PdfNs.addSystemClass(initPdfEditorClass(PdfNs));

}

static void pdf_module_ns_init(QoreNamespace* rns, QoreNamespace* qns, ExceptionSink& xsink) {
    qns->addNamespace(PdfNs.copy());
}

int pdf_check_caller_path(const char* what, bool always, ExceptionSink* xsink) {
#ifdef QORE_HAVE_CALLER_AMBIENT_PREDICATES
    // the code that a lent object was lent to counts, also if the object's methods run with the file system lent
    bool restricted = qore_caller_lent_to_restricts_domain(QDOM_FILESYSTEM);
#else
    bool restricted = always && qore_caller_restricts_domain(QDOM_FILESYSTEM);
#endif
    if (restricted) {
        xsink->raiseException("PERMISSION-DENIED", "the '%s' path cannot be used: the calling code (also the code "
            "that a host-created object was lent to) is restricted from the FILESYSTEM functional domain", what);
        return -1;
    }
    return 0;
}

static void pdf_module_delete() {
}
