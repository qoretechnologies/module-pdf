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

#include "PdfDocument.h"
#include "pdf-module.h"
#include "PdfException.h"

#include <vector>

#include <qpdf/QPDFAcroFormDocumentHelper.hh>
#include <qpdf/QPDFObjectHandle.hh>
#include <qpdf/QPDFExc.hh>

static void pdf_error(ExceptionSink* xsink, const char* msg) {
    xsink->raiseException("PDF-ERROR", "%s", msg);
}

static void pdf_error(ExceptionSink* xsink, const std::exception& e) {
    pdf_raise(xsink, e);
}

QoreListNode* QorePdfDocument::collectWarnings(QPDF& qpdf) {
    QoreListNode* warnings = new QoreListNode();
    std::vector<QPDFExc> qpdf_warnings = qpdf.getWarnings();
    for (const auto& w : qpdf_warnings) {
        warnings->push(new QoreStringNode(w.what()), nullptr);
    }
    return warnings;
}

QorePdfDocument::QorePdfDocument(const std::string& path, const std::string& pwd, ExceptionSink* xsink)
        : password(pwd) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("path", false, xsink)) {
        return;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(path.c_str(), QSEC_READ, xsink)) {
        return;
    }
    if (qore_check_cancel(xsink, "PDF document load")) {
        return;
    }

    try {
        qpdf = std::make_unique<QPDF>();
        qpdf->setSuppressWarnings(true);
        qpdf->processFile(path.c_str(), pwd.empty() ? nullptr : pwd.c_str());
        has_doc = true;
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

QorePdfDocument::QorePdfDocument(const BinaryNode* data, const std::string& pwd, ExceptionSink* xsink)
        : binary_data(data ? static_cast<BinaryNode*>(data->refSelf()) : nullptr), password(pwd) {
    if (!data || data->size() == 0) {
        pdf_error(xsink, "binary data is empty");
        return;
    }
    if (qore_check_cancel(xsink, "PDF document load from memory")) {
        return;
    }

    try {
        qpdf = std::make_unique<QPDF>();
        qpdf->setSuppressWarnings(true);
        // processMemoryFile requires the buffer to remain valid for the lifetime of the QPDF object
        qpdf->processMemoryFile("memory", reinterpret_cast<const char*>(data->getPtr()),
            data->size(), pwd.empty() ? nullptr : pwd.c_str());
        has_doc = true;
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

QorePdfDocument::QorePdfDocument(std::unique_ptr<QPDF> doc) : qpdf(std::move(doc)), has_doc(true) {
}

int QorePdfDocument::pageCount(ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
        return 0;
    }

    try {
        QPDFPageDocumentHelper pdh(*qpdf);
        return static_cast<int>(pdh.getAllPages().size());
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return 0;
    }
}

QoreHashNode* QorePdfDocument::buildMetadataHash(QPDFObjectHandle info, ExceptionSink* xsink) {
    QoreHashNode* metadata = new QoreHashNode(hashdeclPdfMetadata, xsink);
    if (!info.isDictionary()) {
        return metadata;
    }

    auto add_string = [&](const char* key, const char* field) {
        if (info.hasKey(key)) {
            QPDFObjectHandle value = info.getKey(key);
            if (value.isString()) {
                QoreStringNode* qstr = new QoreStringNode(value.getStringValue().c_str());
                metadata->setKeyValue(field, qstr, xsink);
            }
        }
    };

    add_string("/Title", "title");
    add_string("/Author", "author");
    add_string("/Subject", "subject");
    add_string("/Keywords", "keywords");
    add_string("/Creator", "creator");
    add_string("/Producer", "producer");

    return metadata;
}

QoreHashNode* QorePdfDocument::getMetadata(ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
        return nullptr;
    }

    try {
        QPDFObjectHandle info = qpdf->getTrailer().getKey("/Info");
        return buildMetadataHash(info, xsink);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

void QorePdfDocument::applyMetadata(const QoreHashNode* metadata, QPDFObjectHandle& info,
        ExceptionSink* xsink) {
    if (!metadata) {
        return;
    }

    auto set_string = [&](const char* field, const char* key) {
        QoreValue val = metadata->getKeyValue(field);
        if (val.getType() == NT_STRING) {
            QoreStringValueHelper str(val);
            info.replaceKey(key, QPDFObjectHandle::newString(std::string(str->c_str(), str->size())));
        }
    };

    set_string("title", "/Title");
    set_string("author", "/Author");
    set_string("subject", "/Subject");
    set_string("keywords", "/Keywords");
    set_string("creator", "/Creator");
    set_string("producer", "/Producer");

    if (*xsink) {
        pdf_error(xsink, "Failed to set PDF metadata");
    }
}

void QorePdfDocument::setMetadata(const QoreHashNode* metadata, ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
        return;
    }

    try {
        QPDFObjectHandle info = qpdf->getTrailer().getKey("/Info");
        if (!info.isDictionary()) {
            info = QPDFObjectHandle::newDictionary();
        }
        applyMetadata(metadata, info, xsink);
        qpdf->getTrailer().replaceKey("/Info", info);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

void QorePdfDocument::save(const std::string& path, ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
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
    if (qore_check_cancel(xsink, "PDF document save")) {
        return;
    }

    try {
        QPDFWriter writer(*qpdf, path.c_str());
        writer.write();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

BinaryNode* QorePdfDocument::toData(ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
        return nullptr;
    }

    if (qore_check_cancel(xsink, "PDF document serialize")) {
        return nullptr;
    }

    try {
        QPDFWriter writer(*qpdf);
        writer.setOutputMemory();
        writer.write();
        // QPDF transfers ownership of its output buffer to the caller.
        auto buf = writer.getBufferSharedPointer();
        SimpleRefHolder<BinaryNode> result(new BinaryNode);
        result->append(buf->getBuffer(), buf->getSize());
        return result.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

void QorePdfDocument::rotatePages(const QoreListNode* pages, int degrees, ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "PDF document is not initialized");
        return;
    }

    if (degrees % 90 != 0) {
        pdf_error(xsink, "Rotation degrees must be a multiple of 90");
        return;
    }

    try {
        QPDFPageDocumentHelper pdh(*qpdf);
        auto all_pages = pdh.getAllPages();
        for (size_t i = 0; i < pages->size(); ++i) {
            QoreValue val = pages->retrieveEntry(i);
            if (val.getType() != NT_INT) {
                pdf_error(xsink, "Page list must contain integers");
                return;
            }
            int index = val.getInt();
            if (index < 0 || static_cast<size_t>(index) >= all_pages.size()) {
                pdf_error(xsink, "Page index out of range");
                return;
            }
            QPDFPageObjectHelper page = all_pages[index];
            QPDFObjectHandle page_obj = page.getObjectHandle();
            page_obj.replaceKey("/Rotate", QPDFObjectHandle::newInteger(degrees));
        }
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
    }
}

// A page copy alone leaves its form widgets outside the destination AcroForm.
// Keep one destination helper across inputs so qpdf can resolve name collisions.
static void appendDocument(QPDF& dest, QPDFPageDocumentHelper& pages, QPDFAcroFormDocumentHelper& forms,
        QPDF& input, bool first) {
    if (first) {
        auto info = input.getTrailer().getKey("/Info");
        if (info.isDictionary()) {
            if (!info.isIndirect()) {
                info = input.makeIndirectObject(info);
            }
            dest.getTrailer().replaceKey("/Info", dest.copyForeignObject(info));
        }
        auto xmp = input.getRoot().getKey("/Metadata");
        if (xmp.isStream()) {
            dest.getRoot().replaceKey("/Metadata", dest.copyForeignObject(xmp));
        }
    }

    QPDFPageDocumentHelper sourcePages(input);
    QPDFAcroFormDocumentHelper sourceForms(input);
    for (auto& page : sourcePages.getAllPages()) {
        pages.addPage(page, false);
        forms.fixCopiedAnnotations(dest.getAllPages().back(), page.getObjectHandle(), sourceForms);
    }
}

QorePdfDocument* QorePdfDocument::merge(const QoreListNode* inputs, const std::string& pwd,
        ExceptionSink* xsink) {
    if (!inputs || inputs->size() == 0) {
        pdf_error(xsink, "Input list cannot be empty");
        return nullptr;
    }

    if (qore_check_cancel(xsink, "PDF document merge")) {
        return nullptr;
    }

    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("inputs", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);

    try {
        auto out_qpdf = std::make_unique<QPDF>();
        out_qpdf->emptyPDF();
        QPDFPageDocumentHelper out_pdh(*out_qpdf);
        QPDFAcroFormDocumentHelper forms(*out_qpdf);

        for (size_t i = 0; i < inputs->size(); ++i) {
            if (qore_check_cancel(xsink, "PDF document merge")) {
                return nullptr;
            }
            QoreValue val = inputs->retrieveEntry(i);
            if (val.getType() != NT_STRING) {
                pdf_error(xsink, "Input list must contain strings");
                return nullptr;
            }
            QoreStringValueHelper path(val);
            if (smh && !smh->checkFilesystemAccess(path->c_str(), QSEC_READ, xsink)) {
                return nullptr;
            }
            QPDF in_qpdf;
            in_qpdf.setSuppressWarnings(true);
            in_qpdf.processFile(path->c_str(), pwd.empty() ? nullptr : pwd.c_str());
            appendDocument(*out_qpdf, out_pdh, forms, in_qpdf, i == 0);
        }

        return new QorePdfDocument(std::move(out_qpdf));
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreListNode* QorePdfDocument::getWarnings(ExceptionSink* xsink) {
    if (!has_doc || !qpdf) {
        return new QoreListNode();
    }
    return collectWarnings(*qpdf);
}

QorePdfDocument* QorePdfDocument::mergeWithWarnings(const QoreListNode* inputs, const std::string& pwd,
        QoreListNode*& warnings, ExceptionSink* xsink) {
    if (!inputs || inputs->size() == 0) {
        pdf_error(xsink, "Input list cannot be empty");
        return nullptr;
    }

    if (qore_check_cancel(xsink, "PDF document merge")) {
        return nullptr;
    }

    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("inputs", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    warnings = new QoreListNode();

    try {
        auto out_qpdf = std::make_unique<QPDF>();
        out_qpdf->emptyPDF();
        QPDFPageDocumentHelper out_pdh(*out_qpdf);
        QPDFAcroFormDocumentHelper forms(*out_qpdf);

        for (size_t i = 0; i < inputs->size(); ++i) {
            if (qore_check_cancel(xsink, "PDF document merge")) {
                return nullptr;
            }
            QoreValue val = inputs->retrieveEntry(i);
            if (val.getType() != NT_STRING) {
                pdf_error(xsink, "Input list must contain strings");
                return nullptr;
            }
            QoreStringValueHelper path(val);
            if (smh && !smh->checkFilesystemAccess(path->c_str(), QSEC_READ, xsink)) {
                return nullptr;
            }
            QPDF in_qpdf;
            in_qpdf.setSuppressWarnings(true);
            in_qpdf.processFile(path->c_str(), pwd.empty() ? nullptr : pwd.c_str());

            // Collect warnings from this input
            QoreListNode* input_warnings = collectWarnings(in_qpdf);
            for (size_t j = 0; j < input_warnings->size(); ++j) {
                warnings->push(input_warnings->retrieveEntry(j).refSelf(), xsink);
            }
            input_warnings->deref(xsink);

            appendDocument(*out_qpdf, out_pdh, forms, in_qpdf, i == 0);
        }

        return new QorePdfDocument(std::move(out_qpdf));
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

//! Returns the data that a QPDF writer wrote to memory
static BinaryNode* write_to_memory(QPDF& doc) {
    QPDFWriter writer(doc);
    writer.setOutputMemory();
    writer.write();
    // QPDF transfers ownership of its output buffer to the caller.
    auto buf = writer.getBufferSharedPointer();
    SimpleRefHolder<BinaryNode> result(new BinaryNode);
    result->append(buf->getBuffer(), buf->getSize());
    return result.release();
}

QorePdfDocument* QorePdfDocument::mergeData(const QoreListNode* inputs, const std::string& pwd,
        ExceptionSink* xsink) {
    if (!inputs || inputs->size() == 0) {
        pdf_error(xsink, "Input list cannot be empty");
        return nullptr;
    }
    if (qore_check_cancel(xsink, "PDF document merge")) {
        return nullptr;
    }
    try {
        // The inputs and their QPDF objects stay alive until the merged document is written: QPDF reads the data of
        // the copied pages from them when it writes, and a document loaded from memory reads the caller's buffer.
        std::vector<std::unique_ptr<QPDF>> sources;
        auto out_qpdf = std::make_unique<QPDF>();
        out_qpdf->emptyPDF();
        QPDFPageDocumentHelper out_pdh(*out_qpdf);
        QPDFAcroFormDocumentHelper forms(*out_qpdf);
        for (size_t i = 0; i < inputs->size(); ++i) {
            if (qore_check_cancel(xsink, "PDF document merge")) {
                return nullptr;
            }
            QoreValue val = inputs->retrieveEntry(i);
            if (val.getType() != NT_BINARY) {
                pdf_error(xsink, "Input list must contain binary data");
                return nullptr;
            }
            const BinaryNode* data = val.get<const BinaryNode>();
            if (!data->size()) {
                pdf_error(xsink, "binary data is empty");
                return nullptr;
            }
            sources.push_back(std::make_unique<QPDF>());
            QPDF& in_qpdf = *sources.back();
            in_qpdf.setSuppressWarnings(true);
            in_qpdf.processMemoryFile("memory", reinterpret_cast<const char*>(data->getPtr()), data->size(),
                pwd.empty() ? nullptr : pwd.c_str());
            appendDocument(*out_qpdf, out_pdh, forms, in_qpdf, i == 0);
        }
        // the merged document is written while its sources are alive, and loaded again from its own data
        SimpleRefHolder<BinaryNode> merged(write_to_memory(*out_qpdf));
        ReferenceHolder<QorePdfDocument> rv(new QorePdfDocument(*merged, "", xsink), xsink);
        if (*xsink) {
            return nullptr;
        }
        return rv.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreListNode* QorePdfDocument::splitToData(ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "document not initialized");
        return nullptr;
    }
    if (qore_check_cancel(xsink, "PDF document split")) {
        return nullptr;
    }
    try {
        ReferenceHolder<QoreListNode> outputs(new QoreListNode(binaryTypeInfo), xsink);
        QPDFPageDocumentHelper pdh(*qpdf);
        auto pages = pdh.getAllPages();
        for (size_t i = 0; i < pages.size(); ++i) {
            if (qore_check_cancel(xsink, "PDF document split")) {
                return nullptr;
            }
            QPDF out_qpdf;
            out_qpdf.emptyPDF();
            QPDFPageDocumentHelper out_pdh(out_qpdf);
            out_pdh.addPage(pages[i], false);
            outputs->push(write_to_memory(out_qpdf), xsink);
            if (*xsink) {
                return nullptr;
            }
        }
        return outputs.release();
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreListNode* QorePdfDocument::split(const std::string& input, const std::string& output_dir,
        const std::string& prefix, ExceptionSink* xsink) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("input_path", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(input.c_str(), QSEC_READ, xsink)) {
        return nullptr;
    }
    if (smh && !smh->checkFilesystemAccess(output_dir.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
        return nullptr;
    }
    if (qore_check_cancel(xsink, "PDF document split")) {
        return nullptr;
    }

    try {
        QPDF in_qpdf;
        in_qpdf.setSuppressWarnings(true);
        in_qpdf.processFile(input.c_str(), nullptr);
        return splitPages(in_qpdf, output_dir, prefix, smh, xsink);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreListNode* QorePdfDocument::splitTo(const std::string& output_dir, const std::string& prefix,
        ExceptionSink* xsink) {
    if (!has_doc) {
        pdf_error(xsink, "document not initialized");
        return nullptr;
    }
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12)
    if (pdf_check_caller_path("output_dir", false, xsink)) {
        return nullptr;
    }
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(output_dir.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
        return nullptr;
    }
    if (qore_check_cancel(xsink, "PDF document split")) {
        return nullptr;
    }
    try {
        return splitPages(*qpdf, output_dir, prefix, smh, xsink);
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return nullptr;
    }
}

QoreListNode* QorePdfDocument::splitPages(QPDF& in_qpdf, const std::string& output_dir, const std::string& prefix,
        QoreSandboxManagerHelper& smh, ExceptionSink* xsink) {
    ReferenceHolder<QoreListNode> outputs(new QoreListNode(stringTypeInfo), xsink);
    QPDFPageDocumentHelper pdh(in_qpdf);
    auto pages = pdh.getAllPages();

    for (size_t i = 0; i < pages.size(); ++i) {
        if (qore_check_cancel(xsink, "PDF document split")) {
            return nullptr;
        }
        QPDF out_qpdf;
        out_qpdf.emptyPDF();
        QPDFPageDocumentHelper out_pdh(out_qpdf);
        out_pdh.addPage(pages[i], false);

        QoreString out_path;
        out_path.sprintf("%s/%s%zu.pdf", output_dir.c_str(), prefix.c_str(), i + 1);
        // the prefix can name another directory: the file-system policy decides for each file written
        if (smh && !smh->checkFilesystemAccess(out_path.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
            return nullptr;
        }

        QPDFWriter writer(out_qpdf, out_path.c_str());
        writer.write();

        outputs->push(new QoreStringNode(out_path.c_str()), xsink);
        if (*xsink) {
            return nullptr;
        }
    }

    return outputs.release();
}

QoreListNode* QorePdfDocument::splitWithWarnings(const std::string& input, const std::string& output_dir,
        const std::string& prefix, QoreListNode*& warnings, ExceptionSink* xsink) {
    // a path of the calling code (also of the code that a host-created object was lent to; module-pdf#12); checked
    // before anything is allocated
    if (pdf_check_caller_path("input_path", false, xsink)) {
        return nullptr;
    }
    QoreListNode* outputs = new QoreListNode();
    warnings = new QoreListNode();
    QoreSandboxManagerHelper smh(QoreSandboxManagerHelper::Policy);
    if (smh && !smh->checkFilesystemAccess(input.c_str(), QSEC_READ, xsink)) {
        return outputs;
    }
    if (smh && !smh->checkFilesystemAccess(output_dir.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
        return outputs;
    }
    if (qore_check_cancel(xsink, "PDF document split")) {
        return outputs;
    }

    try {
        QPDF in_qpdf;
        in_qpdf.setSuppressWarnings(true);
        in_qpdf.processFile(input.c_str(), nullptr);

        // Collect warnings from input
        QoreListNode* input_warnings = collectWarnings(in_qpdf);
        for (size_t j = 0; j < input_warnings->size(); ++j) {
            warnings->push(input_warnings->retrieveEntry(j).refSelf(), xsink);
        }
        input_warnings->deref(xsink);

        QPDFPageDocumentHelper pdh(in_qpdf);
        auto pages = pdh.getAllPages();

        for (size_t i = 0; i < pages.size(); ++i) {
            if (qore_check_cancel(xsink, "PDF document split")) {
                return outputs;
            }
            QPDF out_qpdf;
            out_qpdf.emptyPDF();
            QPDFPageDocumentHelper out_pdh(out_qpdf);
            out_pdh.addPage(pages[i], false);

            QoreString out_path;
            out_path.sprintf("%s/%s%zu.pdf", output_dir.c_str(), prefix.c_str(), i + 1);
            // the prefix can name another directory: the file-system policy decides for each file written
            if (smh && !smh->checkFilesystemAccess(out_path.c_str(), QSEC_WRITE | QSEC_CREATE, xsink)) {
                return outputs;
            }

            QPDFWriter writer(out_qpdf, out_path.c_str());
            writer.write();

            outputs->push(new QoreStringNode(out_path.c_str()), xsink);
        }

        return outputs;
    } catch (const std::exception& e) {
        pdf_error(xsink, e);
        return outputs;
    }
}
