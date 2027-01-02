# -*- mode: qore; indent-tabs-mode: nil -*-
#! Qore PdfActionBase class definition

/** PdfActionBase.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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

#! @file PdfActionBase.qc Base class for PDF action data providers

#! Contains all public definitions in the PdfDataProvider module
public namespace PdfDataProvider {
#! Base class for PDF action providers
/** Provides common functionality for loading PDFs and writing output.
*/
public class PdfActionBase inherits AbstractDataProvider {
    public {
        #! The fields of a request that are input files, read by the calling process (see runLimited())
        const InputFileKeys = {
            "input_path": True, "image_path": True, "font_path": True, "certificate_path": True,
            "private_key_path": True,
        };
    }

    private:internal {
        #! the bytes of input that the operation of each thread has read (runLimited()), by thread
        static hash<string, int> input_counts = {};
        #! the lock of @ref input_counts
        static Mutex input_lock();
    }

    #! Loads a PdfDocument from a request hash (input_path, data, or location)
    /**
        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is restricted
        from the \c FILESYSTEM functional domain, or from a functional domain of the handler of a location; see
        checkCallerPaths()
    */
    static PdfDocument loadDocument(hash<auto> req) {
        # the path and location are the caller's input (also when this public method is called directly)
        PdfActionBase::checkCallerPaths(req, ("input_path",), ("location",));
        *string password = req.password;
        if (req.input_path) {
            return new PdfDocument(req.input_path, password);
        }
        if (req.location) {
            binary loc_data = FileLocationHandler::getBinaryFileFromLocation(req.location);
            return new PdfDocument(loc_data, password);
        }
        if (req.data) {
            return new PdfDocument(req.data, password);
        }
        throw "PDF-ERROR", "one of 'input_path', 'data', or 'location' must be provided";
    }

    #! Loads a PdfEditor from a request hash (input_path, data, or location)
    /**
        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is restricted
        from the \c FILESYSTEM functional domain, or from a functional domain of the handler of a location; see
        checkCallerPaths()
    */
    static PdfEditor loadEditor(hash<auto> req) {
        # the path and location are the caller's input (also when this public method is called directly)
        PdfActionBase::checkCallerPaths(req, ("input_path",), ("location",));
        *string password = req.password;
        if (req.input_path) {
            return new PdfEditor(req.input_path, password);
        }
        if (req.location) {
            binary loc_data = FileLocationHandler::getBinaryFileFromLocation(req.location);
            return new PdfEditor(loc_data, password);
        }
        if (req.data) {
            return new PdfEditor(req.data, password);
        }
        throw "PDF-ERROR", "one of 'input_path', 'data', or 'location' must be provided";
    }

    #! Loads a PdfEditor from a request hash using a custom password field
    /**
        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is restricted
        from the \c FILESYSTEM functional domain, or from a functional domain of the handler of a location; see
        checkCallerPaths()
    */
    static PdfEditor loadEditorWithPassword(hash<auto> req, *string password) {
        # the path and location are the caller's input (also when this public method is called directly)
        PdfActionBase::checkCallerPaths(req, ("input_path",), ("location",));
        if (req.input_path) {
            return new PdfEditor(req.input_path, password);
        }
        if (req.location) {
            binary loc_data = FileLocationHandler::getBinaryFileFromLocation(req.location);
            return new PdfEditor(loc_data, password);
        }
        if (req.data) {
            return new PdfEditor(req.data, password);
        }
        throw "PDF-ERROR", "one of 'input_path', 'data', or 'location' must be provided";
    }

    #! Gets binary PDF data for use with PdfRenderer static methods
    /** Returns the binary data from the request, resolving from input_path, data, or location.
        @param req the request hash
        @return binary PDF data for the renderer
    */
    static binary getRendererData(hash<auto> req) {
        # the path and location are the caller's input (also when this public method is called directly)
        PdfActionBase::checkCallerPaths(req, ("input_path",), ("location",));
        if (req.data) {
            return req.data;
        }
        if (req.location) {
            return FileLocationHandler::getBinaryFileFromLocation(req.location);
        }
        if (req.input_path) {
            return ReadOnlyFile::readBinaryFile(req.input_path);
        }
        throw "PDF-ERROR", "one of 'input_path', 'data', or 'location' must be provided";
    }

    #! Determines if the request uses a file path input
    static bool hasFilePathInput(hash<auto> req) {
        return exists req.input_path && req.input_path.val();
    }

    #! Returns the output response hash for PDF-producing actions
    /** Handles writing to output_path, output_location, and returning data.

        @param pdf_data serialized PDF binary data
        @param req the original request hash
        @return response hash with output_path, output_location, data, and size
    */
    static hash<auto> makeOutputResponse(binary pdf_data, hash<auto> req) {
        # the paths and location are the caller's input (also when this public method is called directly); with
        # overwrite, the input file is written
        PdfActionBase::checkCallerPaths(req, req.overwrite ? ("output_path", "input_path") : ("output_path",),
            ("output_location",));
        hash<auto> response = {};

        # Write to output_path if specified
        # a path is tested with val(): "0" is a path
        if (req.output_path.val()) {
            PdfActionBase::writeBinaryFile(req.output_path, pdf_data);
            response."output_path" = req.output_path;
        } else if (req.overwrite && PdfActionBase::hasFilePathInput(req)) {
            # Overwrite input file with atomic temp + rename
            string output_path = req.input_path;
            PdfActionBase::replaceFile(output_path, pdf_data);
            response."output_path" = output_path;
        }

        # Write to output_location if specified
        if (req.output_location.val()) {
            FileLocationHandler::writeFileToLocation(req.output_location, pdf_data);
            response."output_location" = req.output_location;
        }

        # Determine if we should return data in the response
        bool has_output = exists req.output_path || exists req.output_location
            || (req.overwrite && PdfActionBase::hasFilePathInput(req));
        bool do_return_data = exists req.return_data ? req.return_data : !has_output;
        if (do_return_data) {
            response."data" = pdf_data;
        }

        response."size" = pdf_data.size();
        return response;
    }

    #! Saves a PdfEditor to the appropriate output and returns response fields
    /** Handles the overwrite pattern with temp file + rename.

        @param editor the PdfEditor to save
        @param req the request hash (needs output_path, output_location, return_data, overwrite, input_path)
        @return response hash with output_path, output_location, data, and size
    */
    static hash<auto> saveEditorOutput(PdfEditor editor, hash<auto> req) {
        # the paths and location are the caller's input (also when this public method is called directly); with
        # overwrite, the input file is written
        PdfActionBase::checkCallerPaths(req, req.overwrite ? ("output_path", "input_path") : ("output_path",),
            ("output_location",));
        # Determine if we need binary output for location or return_data
        bool has_output_path = exists req.output_path && req.output_path.val();
        bool has_output_location = exists req.output_location && req.output_location.val();
        bool has_output = has_output_path || has_output_location;
        bool do_return_data = exists req.return_data ? req.return_data : !has_output;
        bool needs_binary = has_output_location || do_return_data || !has_output_path;

        hash<auto> response = {};
        *binary pdf_data;

        if (needs_binary) {
            pdf_data = editor.saveToMemory();
        }

        # Write to output_path if specified
        if (has_output_path) {
            if (req.output_path == req.input_path) {
                # Atomic overwrite with a new temporary file
                PdfActionBase::replaceFile(req.output_path, pdf_data ?? editor.saveToMemory());
            } else {
                if (pdf_data) {
                    PdfActionBase::writeBinaryFile(req.output_path, pdf_data);
                } else {
                    editor.save(req.output_path);
                }
            }
            response."output_path" = req.output_path;
        } else if (req.overwrite && PdfActionBase::hasFilePathInput(req)) {
            # Overwrite input file
            string output_path = req.input_path;
            PdfActionBase::replaceFile(output_path, pdf_data ?? editor.saveToMemory());
            response."output_path" = output_path;
        }

        # Write to output_location if specified
        if (has_output_location) {
            if (!pdf_data) {
                pdf_data = editor.saveToMemory();
            }
            FileLocationHandler::writeFileToLocation(req.output_location, pdf_data);
            response."output_location" = req.output_location;
        }

        # Return data if requested
        if (do_return_data) {
            if (!pdf_data) {
                pdf_data = editor.saveToMemory();
            }
            response."data" = pdf_data;
        }

        # Set size
        if (pdf_data) {
            response."size" = pdf_data.size();
        } else if (response.output_path) {
            response."size" = hstat(response.output_path).size;
        }

        return response;
    }

    #! Saves a PdfDocument to the appropriate output and returns response fields
    static hash<auto> saveDocumentOutput(PdfDocument doc, hash<auto> req) {
        binary pdf_data = doc.toData();
        return PdfActionBase::makeOutputResponse(pdf_data, req);
    }

    #! Validates that an output destination is specified for modifying actions
    /** Throws an error if no output destination is configured.
    */
    static validateOutputRequired(hash<auto> req) {
        if (!req.output_path && !req.output_location && !req.return_data && !req.overwrite) {
            throw "PDF-ERROR", "one of 'output_path', 'output_location', 'return_data', or "
                "'overwrite' must be specified";
        }
    }

    #! Refuses the filesystem paths and locations of a request if the calling code is restricted from them
    /** Library code runs with its own %Program's options, so the paths and locations that the calling code gives are
        refused before anything is read or written if that code is restricted from the \c FILESYSTEM functional
        domain (for example with \c PO_NO_FILESYSTEM), also when the provider was lent to that code by the host (see
        @ref Qore::SandboxManager::isLentToRestricted() "SandboxManager::isLentToRestricted()"); a location is refused
        if that code is restricted from a functional domain that the handler of the location's scheme uses for its
        caller (see @ref FileLocationHandler::AbstractFileLocationHandler::getCallerDomains()
        "AbstractFileLocationHandler::getCallerDomains()").

        @param req the request
        @param paths the fields of the request that are filesystem paths; a field of a nested hash is given with
        \c "." (ex: \c "watermark.font.font_path"), and \c "[]" after the name of a field that holds a list stands
        for each of its elements (ex: \c "placements[].image_path", \c "inputs[]")
        @param locations the fields of the request that are FileLocationHandler locations

        @throw LOCATION-ERROR, PARSE-ERROR the options of a location cannot be parsed or are not literal values
        @throw PERMISSION-DENIED the calling code is restricted from the \c FILESYSTEM functional domain or from a
        functional domain of the handler of a location
    */
    static checkCallerPaths(hash<auto> req, list<string> paths, *list<string> locations) {
        if (PdfLimits::inChild()) {
            # the child process of an operation reads no file or location: the calling process reads them
            foreach string field in (paths) {
                foreach auto v in (PdfActionBase::getFieldValues(req, field.split("."))) {
                    if (exists v) {
                        throw "PERMISSION-DENIED", sprintf("the %y field of the request cannot be used in the child "
                            "process of a PDF operation, which reads no file", field);
                    }
                }
            }
            foreach string field in (locations) {
                if (exists req{field}) {
                    throw "PERMISSION-DENIED", sprintf("the %y field of the request cannot be used in the child "
                        "process of a PDF operation, which reads no location", field);
                }
            }
        }
        foreach string field in (paths) {
            foreach auto v in (PdfActionBase::getFieldValues(req, field.split("."))) {
                if (exists v && SandboxManager::isLentToRestricted(DOM_FILESYSTEM)) {
                    throw "PERMISSION-DENIED", sprintf("the %y field of the request cannot be used: the calling code "
                        "is restricted from the FILESYSTEM functional domain", field);
                }
            }
        }
        foreach string field in (locations) {
            if (exists req{field}) {
                PdfActionBase::checkCallerLocation(field, req{field});
            }
        }
    }

    #! Returns the values of the given field of a request
    /** @param v the value to search
        @param path the components of the field's name; a component that ends in \c "[]" stands for each element of
        a list

        @return the values found; a value that is not a hash where a hash is expected (or not a list where a list is
        expected) has no fields
    */
    private static list<auto> getFieldValues(auto v, list<string> path) {
        if (!path) {
            return (v,);
        }
        string key = shift path;
        bool each = key =~ /\[\]$/;
        if (each) {
            splice key, -2;
        }
        if (v.typeCode() != NT_HASH) {
            return ();
        }
        auto fv = v{key};
        if (!each) {
            return PdfActionBase::getFieldValues(fv, path);
        }
        list<auto> rv = ();
        if (fv.typeCode() == NT_LIST) {
            foreach auto e in (fv) {
                rv += PdfActionBase::getFieldValues(e, path);
            }
        }
        return rv;
    }

    #! Refuses a location given in a request if the calling code is restricted from a functional domain of its handler
    /** @param field the name of the request field, for the error message
        @param location the location

        @throw LOCATION-ERROR, PARSE-ERROR the options of the location cannot be parsed or are not literal values
        @throw PERMISSION-DENIED the calling code is restricted from a functional domain of the location's handler
    */
    private static checkCallerLocation(string field, string location) {
        # the scheme as FileLocationHandler reads it
        string scheme = (location =~ x/^([A-Za-z0-9_][A-Za-z0-9_+.-]*):\/\//)[0] ?? "file";
        AbstractFileLocationHandler handler;
        try {
            handler = FileLocationHandler::getHandler(scheme);
        } catch (hash<ExceptionInfo> ex) {
            if (ex.err == "SCHEME-ERROR") {
                # an unknown scheme is refused when the location is used
                return;
            }
            rethrow;
        }
        # the options at the end of the location, as FileLocationHandler takes them
        *hash<auto> opts = get_location_options(location);
        int dom = handler.getCallerDomains(scheme, opts);
        if (dom && SandboxManager::isLentToRestricted(dom)) {
            throw "PERMISSION-DENIED", sprintf("the %y field of the request cannot be used: the calling code is "
                "restricted from a functional domain of the handler of %y locations", field, scheme);
        }
        # the domains of a conn location are only those of the options that name a file or a proxy; its handler gives
        # the options that the caller adds to the handler that it resolves the location to, which judges the calling
        # code as SandboxManager::isCallerRestricted() does; for the code that a host-created provider was lent to,
        # which that does not see, any options are refused here if that code is restricted from the file system or the
        # network
        if (opts && (scheme == "conn" || scheme == "connection")
                && ((SandboxManager::isLentToRestricted(DOM_FILESYSTEM)
                        && !SandboxManager::isCallerRestricted(DOM_FILESYSTEM))
                    || (SandboxManager::isLentToRestricted(DOM_NETWORK)
                        && !SandboxManager::isCallerRestricted(DOM_NETWORK)))) {
            throw "PERMISSION-DENIED", sprintf("the options of the location in the %y field of the request cannot be "
                "used: the calling code is restricted from the FILESYSTEM or NETWORK functional domain", field);
        }
    }

    #! Replaces a file with the given data atomically: the data is written to a new file next to it, which is renamed
    /** The new file has a random name and is created exclusively (\c O_EXCL), so a file or symbolic link that another
        user created at a predictable name is never written through (module-pdf#10)

        @param path the file to replace
        @param data the new content of the file

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is restricted
        from the \c FILESYSTEM functional domain; see checkCallerPaths()
    */
    static replaceFile(string path, binary data) {
        # the path is the caller's input when this public method is called directly
        PdfActionBase::checkCallerPaths({"path": path}, ("path",));
        string temp_path;
        File f();
        int tries = 0;
        while (True) {
            temp_path = sprintf("%s.%s.tmp", path, get_random_string(16));
            try {
                f.open2(temp_path, O_CREAT | O_EXCL | O_WRONLY);
                break;
            } catch (hash<ExceptionInfo> ex) {
                # another file has the name: another name is tried
                if (!PdfLimits::isStopError(ex.err) && exists hlstat(temp_path) && ++tries < 10) {
                    continue;
                }
                rethrow;
            }
        }
        on_error {
            f.close();
            unlink(temp_path);
        }
        f.write(data);
        f.close();
        rename(temp_path, path);
    }

    #! Writes binary data to a file
    /**
        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is restricted
        from the \c FILESYSTEM functional domain, or from a functional domain of the handler of a location; see
        checkCallerPaths()
    */
    static writeBinaryFile(string path, binary data) {
        # the path is the caller's input when this public method is called directly
        PdfActionBase::checkCallerPaths({"path": path}, ("path",));
        File f();
        f.open2(path, O_CREAT | O_WRONLY | O_TRUNC);
        f.write(data);
    }

    #! Returns the input document of a request (\c input_path, a location or \c data), read by this process
    /** The file or location is read as the calling code may read it, before the document is decoded in a child
        process (see @ref PdfDataProvider::PdfLimits "PdfLimits").

        @param req the request
        @param location_field the field of the request that is the input document's location
        @param data_first if \c data is taken before the location (as the actions that render and read documents
        do), not after it (as the editing actions do)

        @return the document, or @ref nothing if the request gives none

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from the \c FILESYSTEM functional domain, or from a functional domain of the handler of the
        location; see checkCallerPaths()
    */
    static *binary inputData(hash<auto> req, string location_field = "location", bool data_first = False) {
        # a path is tested with val(): "0" is a path
        if (req.input_path.val()) {
            return PdfActionBase::readInputFile(req.input_path);
        }
        # empty data are not given when the request has a location
        if (data_first && exists req.data && (req.data.size() || !req{location_field}.val())) {
            return req.data;
        }
        if (req{location_field}.val()) {
            return PdfActionBase::readLocationForChild(req{location_field});
        }
        if (exists req.data) {
            return req.data;
        }
    }

    #! Reads a location for the child process of an operation, up to the input limit
    /** The location is read as a stream, as the calling code may read it, and reading stops when it is larger than
        @ref PdfDataProvider::PdfLimits::MaxInput "MaxInput" bytes; in an operation of an action (runLimited()),
        reading stops when the input of the operation is larger.

        @throw PDF-LIMIT-ERROR the location, or the input of its operation, is larger than
        @ref PdfDataProvider::PdfLimits::MaxInput "MaxInput" bytes (reason \c too-large)
        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from a functional domain of the handler of the location; see checkCallerPaths()
    */
    static binary readLocationForChild(string location) {
        if (PdfLimits::inChild()) {
            throw "PERMISSION-DENIED", sprintf("the location %y cannot be read in the child process of a PDF "
                "operation", location);
        }
        # the location is the caller's input (also when this public method is called directly)
        PdfActionBase::checkCallerLocation("location", location);
        InputStream stream = FileLocationHandler::getBinaryStreamFromLocation(location);
        list<binary> chunks = ();
        int size = 0;
        while (*binary chunk = stream.read(1024 * 1024)) {
            size += chunk.size();
            if (size > PdfLimits::MaxInput) {
                PdfLimits::refuse(PdfLimits::ReasonTooLarge, sprintf("the location %y exceeds %d bytes", location,
                    PdfLimits::MaxInput));
            }
            PdfActionBase::countInput(chunk.size());
            push chunks, chunk;
        }
        binary rv = binary();
        map rv += $1, chunks;
        return rv;
    }

    #! Reads an input document file for the calling code, as readFileForChild()
    /** @throw FILESYSTEM-ACCESS-DENIED, PERMISSION-DENIED the calling code may not read the file
        @throw PDF-ERROR the file cannot be read
    */
    static binary readInputFile(string path) {
        return PdfActionBase::readFileForChild(path, "PDF");
    }

    #! Reads a file of a request for the child process, as the calling code may read it
    /** Only a regular file is read, and its size is checked before it is read: a file larger than
        @ref PdfDataProvider::PdfLimits::MaxInput "PdfLimits::MaxInput" is refused, and in an operation of an action
        (runLimited()) a file that makes the input of the operation larger.

        @param path the file
        @param what what the file is, for the error's description (ex: \c "PDF")

        @throw FILESYSTEM-ACCESS-DENIED, PERMISSION-DENIED the calling code (also the code that a host-created
        provider was lent to) may not read the file; see checkCallerPaths()
        @throw PDF-LIMIT-ERROR the file, or the input of its operation, is too large (reason \c too-large)
        @throw PDF-ERROR the file cannot be read, or is not a regular file (ex: a FIFO or a device)
    */
    static binary readFileForChild(string path, string what) {
        if (PdfLimits::inChild()) {
            throw "PERMISSION-DENIED", sprintf("the %s file %y cannot be read in the child process of a PDF operation",
                what, path);
        }
        # the path is the caller's input (also when this public method is called directly): nothing is opened or
        # measured for code that may not use files
        PdfActionBase::checkCallerPaths({"path": path}, ("path",));
        binary data;
        try {
            # a FIFO or device has no size: only a regular file is opened, without blocking if the path has become
            # another file, and the open file is checked again
            *hash<StatInfo> st = hstat(path);
            if (!st) {
                throw "PDF-ERROR", sprintf("cannot read %s file %y: %s", what, path, strerror());
            }
            if (st.type != "REGULAR") {
                throw "PDF-ERROR", sprintf("cannot read %s file %y: it is not a regular file", what, path);
            }
            File f();
            f.open2(path, O_RDONLY | O_NONBLOCK);
            hash<StatInfo> info = f.hstat();
            if (info.type != "REGULAR") {
                throw "PDF-ERROR", sprintf("cannot read %s file %y: it is not a regular file", what, path);
            }
            int size = info.size;
            if (size > PdfLimits::MaxInput) {
                PdfLimits::refuse(PdfLimits::ReasonTooLarge, sprintf("the %s file %y exceeds %d bytes", what, path,
                    PdfLimits::MaxInput));
            }
            PdfActionBase::countInput(size);
            data = f.readBinary(size) ?? binary();
        } catch (hash<ExceptionInfo> ex) {
            if (ex.err == "FILESYSTEM-ACCESS-DENIED" || ex.err == "PERMISSION-DENIED" || ex.err == PdfLimits::Error
                || ex.err == "PDF-ERROR" || PdfLimits::isStopError(ex.err)) {
                rethrow;
            }
            throw "PDF-ERROR", sprintf("cannot read %s file %y: %s", what, path, ex.desc);
        }
        return data;
    }

    #! Returns the request for the child process: the input document as data, without its files and locations
    /** The outputs are removed: they are written by this process with the result of the child (see
        @ref PdfDataProvider::PdfLimits "PdfLimits").

        @param req the request
        @param location_field the field of the request that is the input document's location
        @param data_first if \c data is taken before the location (see inputData())

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from the \c FILESYSTEM functional domain, or from a functional domain of the handler of the
        location; see checkCallerPaths()
    */
    static hash<auto> childRequest(hash<auto> req, string location_field = "location", bool data_first = False) {
        # the caller's hash can have a narrower value type (ex: hash<string, string>)
        hash<auto> rv = PdfActionBase::untypedCopy(req - ("input_path", location_field, "output_path",
            "output_location", "overwrite", "output_dir", "return_data"));
        *binary data = PdfActionBase::inputData(req, location_field, data_first);
        if (exists data) {
            rv.data = data;
        }
        return rv;
    }

    #! Returns an image specification for the child process, with the image file read as \c image_data
    /** An empty \c image_path is no path: it is removed, and \c image_data is used.

        @param image the image specification

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from the \c FILESYSTEM functional domain; see checkCallerPaths()
        @throw PDF-ERROR the image file cannot be read
    */
    static *hash<auto> imageForChild(*hash<auto> image) {
        if (!exists image.image_path) {
            return image;
        }
        # the caller's hash can have a narrower value type (ex: hash<string, string>)
        hash<auto> spec = PdfActionBase::untypedCopy(image);
        # a path is tested with val(): "0" is a path
        if (spec.image_path.val()) {
            spec.image_data = PdfActionBase::readFileForChild(spec.image_path, "image");
        }
        remove spec.image_path;
        return spec;
    }

    #! Returns a font specification for the child process, with the font file read as \c font_data
    /** The font file is read here, as the calling code may read it: the child process gets no path. An empty
        \c font_path is no path: it is removed, and the other members are used.

        @param spec the font specification

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from the \c FILESYSTEM functional domain; see checkCallerPaths()
        @throw PDF-ERROR the font file cannot be read
    */
    static *hash<auto> fontForChild(*hash<auto> spec) {
        if (!exists spec.font_path) {
            return spec;
        }
        # the caller's hash can have a narrower value type (ex: hash<string, string>)
        hash<auto> font = PdfActionBase::untypedCopy(spec);
        if (font.font_path.val()) {
            font.font_data = PdfActionBase::readFileForChild(font.font_path, "font");
        }
        remove font.font_path;
        return font;
    }

    #! Returns a copy of a hash whose values can have any type
    static hash<auto> untypedCopy(hash<auto> h) {
        hash<auto> rv = {};
        foreach hash<auto> i in (h.pairIterator()) {
            rv{i.key} = i.value;
        }
        return rv;
    }

    #! Writes the document that a child process made for an editing action and returns the response fields
    /** As saveEditorOutput(), with the document as data: an \c output_path that is the \c input_path, or the input
        file with \c overwrite, is replaced atomically; the document is returned when \c return_data is set, or when
        it is written to no \c output_path and no \c output_location (\c overwrite alone returns it too).
    */
    static hash<auto> makeEditorOutputResponse(binary pdf_data, hash<auto> req) {
        # the paths and location are the caller's input; with overwrite, the input file is written
        PdfActionBase::checkCallerPaths(req, req.overwrite ? ("output_path", "input_path") : ("output_path",),
            ("output_location",));
        # a path is tested with val(): "0" is a path
        bool has_output_path = req.output_path.val();
        bool has_output_location = req.output_location.val();
        bool do_return_data = exists req.return_data ? req.return_data : !(has_output_path || has_output_location);

        hash<auto> response = {};
        if (has_output_path) {
            if (req.output_path == req.input_path) {
                PdfActionBase::replaceFile(req.output_path, pdf_data);
            } else {
                PdfActionBase::writeBinaryFile(req.output_path, pdf_data);
            }
            response."output_path" = req.output_path;
        } else if (req.overwrite && PdfActionBase::hasFilePathInput(req)) {
            PdfActionBase::replaceFile(req.input_path, pdf_data);
            response."output_path" = req.input_path;
        }
        if (has_output_location) {
            FileLocationHandler::writeFileToLocation(req.output_location, pdf_data);
            response."output_location" = req.output_location;
        }
        if (do_return_data) {
            response."data" = pdf_data;
        }
        response."size" = pdf_data.size();
        return response;
    }

    #! Runs an operation of an action in a child process with limits (see @ref PdfDataProvider::PdfLimits "PdfLimits")
    /** The files of the caller's request are counted by their sizes first; then its files and locations are read by
        \a build in the calling thread, with no time limit, and reading stops when the input of the operation exceeds
        @ref PdfDataProvider::PdfLimits::MaxInput "MaxInput"; only then does the operation wait for a place.  The
        input is limited for each operation, not for several operations together.

        @param operation the name of the operation
        @param request the caller's request
        @param build makes the request of the child: reads the files and locations of \a request

        @throw PDF-LIMIT-ERROR a limit was exceeded, or the child process cannot be started
    */
    static auto runLimited(string operation, hash<auto> request, code build) {
        PdfActionBase::checkFileSizes(request);
        return PdfLimits::runWithInput(operation, auto sub () {
            # counts what the readers of this class read for this operation only (also in a nested operation)
            int tid = gettid();
            # the outer count comes back when the operation ends, also when its thread is cancelled
            # (see PdfLimitsCleanup)
            PdfLimitsCleanup restore;
            {
                AutoLock al(input_lock);
                *int outer = input_counts{tid};
                input_counts{tid} = 0;
                restore = new PdfLimitsCleanup(sub () {
                    AutoLock rl(input_lock);
                    if (exists outer) {
                        input_counts{tid} = outer;
                    } else {
                        remove input_counts{tid};
                    }
                });
            }
            return build();
        });
    }

    #! Counts input that the current thread's operation reads (runLimited()); outside an operation, nothing
    private:internal static countInput(int bytes) {
        int tid = gettid();
        AutoLock al(input_lock);
        *int count = input_counts{tid};
        if (!exists count) {
            return;
        }
        # compared without adding, so that no sum can overflow
        if (bytes > PdfLimits::MaxInput - count) {
            PdfLimits::refuse(PdfLimits::ReasonTooLarge, sprintf("the input of the PDF operation exceeds %d bytes",
                PdfLimits::MaxInput));
        }
        input_counts{tid} = count + bytes;
    }

    #! Refuses a request whose files are larger together than @ref PdfDataProvider::PdfLimits::MaxInput "MaxInput"
    /** Counts the files of the request (its input, image, font, certificate and key files, the inputs of a merge)
        by their sizes, before any is read; a file that cannot be read is left to the reader.

        @throw PERMISSION-DENIED the calling code (also the code that a host-created provider was lent to) is
        restricted from the \c FILESYSTEM functional domain; see checkCallerPaths()
    */
    static checkFileSizes(hash<auto> request) {
        int size = 0;
        foreach string path in (PdfActionBase::filePaths(request)) {
            # the paths are the caller's input (also when this public method is called directly): nothing is measured
            # for code that may not use files
            PdfActionBase::checkCallerPaths({"path": path}, ("path",));
            try {
                size += hstat(path).size;
            } catch (hash<ExceptionInfo> ex) {
                if (ex.err == "FILESYSTEM-ACCESS-DENIED" || ex.err == "PERMISSION-DENIED"
                        || PdfLimits::isStopError(ex.err)) {
                    rethrow;
                }
                # the reader reports it
            }
        }
        if (size > PdfLimits::MaxInput) {
            PdfLimits::refuse(PdfLimits::ReasonTooLarge, sprintf("the files of the PDF operation exceed %d bytes "
                "together", PdfLimits::MaxInput));
        }
    }

    #! Returns the input files of a request: its input, image, font, certificate and key files, and merge inputs
    private static list<string> filePaths(auto v, bool top = True) {
        list<string> rv = ();
        switch (v.typeCode()) {
            case NT_HASH:
                foreach string key in (keys v) {
                    # the keys of the form data are the names of the document's fields
                    if (top && PdfLimits::DocumentNameFields{key}) {
                        continue;
                    }
                    if (InputFileKeys{key} && v{key}.typeCode() == NT_STRING && v{key}.val()) {
                        push rv, v{key};
                    } else if (top && key == "inputs" && v{key}.typeCode() == NT_LIST) {
                        rv += select v{key}, $1.typeCode() == NT_STRING;
                    } else {
                        rv += PdfActionBase::filePaths(v{key}, False);
                    }
                }
                break;
            case NT_LIST:
                foreach auto e in (v) {
                    rv += PdfActionBase::filePaths(e, False);
                }
                break;
        }
        return rv;
    }

    #! Validates an image specification (image_path or image_data) before modifying any page
    /** @return the image dimensions hash (\c width, \c height)
        @throw PERMISSION-DENIED the calling code is restricted from the \c FILESYSTEM functional domain
        @throw PDF-ERROR missing, unreadable, or damaged image
    */
    static hash<auto> validateImageSpec(hash<auto> spec) {
        if (spec.image_path) {
            PdfActionBase::checkCallerPaths({"image_path": spec.image_path}, ("image_path",));
            try {
                ReadOnlyFile f(spec.image_path);
            } catch (hash<ExceptionInfo> ex) {
                if (ex.err == "FILESYSTEM-ACCESS-DENIED" || ex.err == "PERMISSION-DENIED"
                        || PdfLimits::isStopError(ex.err)) {
                    rethrow;
                }
                throw "PDF-ERROR", sprintf("cannot read image file %y: %s", spec.image_path, ex.desc);
            }
            return PdfEditor::getImageDimensions(spec.image_path);
        }
        if (spec.image_data) {
            return PdfEditor::getImageDimensionsFromData(spec.image_data);
        }
        throw "PDF-ERROR", "image_path or image_data is required";
    }

    #! Validates a font specification (structure, font_path access, and loadability) before modifying any page
    /** @throw PERMISSION-DENIED the calling code is restricted from the \c FILESYSTEM functional domain
        @throw PDF-ERROR invalid font specification or missing/unreadable/corrupt font file
    */
    static validateFontSpec(*hash<auto> font) {
        if (!font) {
            return;
        }
        hash<Qore::Pdf::PdfFontSpec> spec = cast<hash<Qore::Pdf::PdfFontSpec>>(font);
        if (!spec.font_path.val() && exists spec.font_data) {
            # a font given as data is probe-loaded as well, also empty data: drawing with it fails
            PdfWriter probe_writer();
            probe_writer.addBlankPage();
            PdfEditor probe_editor(probe_writer.saveToMemory());
            probe_editor.drawText(0, " ", 0.0, 0.0, <Qore::Pdf::PdfTextStyle>{"font": spec}, 0.0, 0.0);
            return;
        }
        if (spec.font_path.val()) {
            PdfActionBase::checkCallerPaths({"font_path": spec.font_path}, ("font_path",));
            try {
                ReadOnlyFile f(spec.font_path);
            } catch (hash<ExceptionInfo> ex) {
                if (ex.err == "FILESYSTEM-ACCESS-DENIED" || ex.err == "PERMISSION-DENIED"
                        || PdfLimits::isStopError(ex.err)) {
                    rethrow;
                }
                throw "PDF-ERROR", sprintf("cannot read font file %y: %s", spec.font_path, ex.desc);
            }
            # Probe-load the font on a disposable in-memory page so corrupt/unsupported font files fail before
            # modifying any page or writing output, even when skip_page_errors is True
            PdfWriter probe_writer();
            probe_writer.addBlankPage();
            PdfEditor probe_editor(probe_writer.saveToMemory());
            probe_editor.drawText(0, " ", 0.0, 0.0, <Qore::Pdf::PdfTextStyle>{"font": spec}, 0.0, 0.0);
        }
    }

    #! Validates a color specification (structure and hex color format) before modifying any page
    /** @throw PDF-ERROR invalid hex color format
    */
    static validateColorSpec(*hash<auto> color) {
        if (!color) {
            return;
        }
        hash<Qore::Pdf::PdfColor> spec = cast<hash<Qore::Pdf::PdfColor>>(color);
        if (exists spec.hex && spec.hex !~ /^#?(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/) {
            throw "PDF-ERROR", sprintf("invalid hex color format: %y", spec.hex);
        }
    }

    #! Validates a position specification (preset, origin, position_mode) before modifying any page
    /** @param pos optional position hash
        @param allowed_presets optional list of presets accepted by the calling action; defaults to all 7 presets
        @throw PDF-ERROR invalid preset, origin, or position_mode
    */
    static validatePosition(*hash<auto> pos, *list<string> allowed_presets) {
        if (!pos) {
            return;
        }
        if (pos.preset) {
            list<string> valid_presets = allowed_presets ?? (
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
        }
        if (pos.origin) {
            list<string> valid_origins = (
                PdfPositionOrigin::TopLeft,
                PdfPositionOrigin::BottomLeft,
            );
            if (!inlist(pos.origin, valid_origins)) {
                throw "PDF-ERROR", sprintf("invalid origin %y; allowed values: %y",
                    pos.origin, valid_origins);
            }
        }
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
    }

    #! Validates a single 0-based page index against the document page count
    /** @throw PDF-ERROR page index is outside 0..page_count-1
    */
    static validatePageIndex(int page_index, int page_count) {
        if (page_index < 0 || page_index >= page_count) {
            throw "PDF-ERROR", sprintf("page index %d out of range (document has %d page%s)",
                page_index, page_count, page_count == 1 ? "" : "s");
        }
    }

    #! Resolves a page_selection hash into validated target page indices
    /** Raises \c PDF-ERROR if \c from_page > \c to_page (empty range), and enforces one consistent rule for
        out-of-range page indices across all multi-page actions.
    */
    static list<int> resolvePageSelection(*hash<auto> selection, int page_count, list<int> default_pages,
            bool skip_page_errors, reference<list<string>> warnings) {
        list<int> raw_pages;
        if (!selection) {
            raw_pages = default_pages;
        } else if (selection.all) {
            raw_pages = range(page_count);
        } else if (selection.pages) {
            raw_pages = selection.pages;
        } else if (exists selection.from_page || exists selection.to_page) {
            int from_page = selection.from_page ?? 0;
            int to_page = selection.to_page ?? (page_count - 1);
            if (to_page < from_page) {
                throw "PDF-ERROR", sprintf("invalid empty page range: from_page (%d) is greater than to_page (%d)",
                    from_page, to_page);
            }
            raw_pages = range(from_page, to_page + 1);
        } else {
            raw_pages = default_pages;
        }
        return PdfActionBase::resolveTargetPages(raw_pages, page_count, skip_page_errors, \warnings);
    }

    #! Validates a list of target page indices with one consistent rule across all actions
    /** When \a skip_page_errors is @ref False (default), any out-of-range page index raises \c PDF-ERROR before any
        page is modified.  When \a skip_page_errors is @ref True, out-of-range page indices are skipped and recorded in
        \a warnings.
    */
    static list<int> resolveTargetPages(list<int> pages, int page_count, bool skip_page_errors,
            reference<list<string>> warnings) {
        list<int> valid = ();
        foreach int page_index in (pages) {
            if (page_index < 0 || page_index >= page_count) {
                if (!skip_page_errors) {
                    PdfActionBase::validatePageIndex(page_index, page_count);
                }
                push warnings, sprintf("Skipping invalid page index %d", page_index);
                continue;
            }
            push valid, page_index;
        }
        return valid;
    }
}
}
