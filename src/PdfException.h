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

#ifndef _QORE_PDF_EXCEPTION_H
#define _QORE_PDF_EXCEPTION_H

#include <qore/Qore.h>

#include <exception>
#include <new>

//! Raises the Qore exception for a C++ exception of a PDF library
/** An allocation failure is a \c MEMORY-ALLOCATION-ERROR (in the child process of a PDF operation, the memory limit
    was reached: see PdfLimits), any other exception a \c PDF-ERROR.

    @param xsink the exception sink
    @param e the C++ exception
    @param out_of_memory true if the library reported an allocation failure in an exception of its own type
*/
DLLLOCAL inline void pdf_raise(ExceptionSink* xsink, const std::exception& e, bool out_of_memory = false) {
    if (out_of_memory || dynamic_cast<const std::bad_alloc*>(&e)) {
        xsink->raiseException("MEMORY-ALLOCATION-ERROR", "%s", e.what());
        return;
    }
    xsink->raiseException("PDF-ERROR", "%s", e.what());
}

#endif
