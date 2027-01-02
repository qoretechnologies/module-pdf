# -*- mode: qore; indent-tabs-mode: nil -*-
#! @file PdfLimits.qc limits on memory and time for the PDF operations of the module's actions

/** PdfLimits.qc Copyright (C) 2026 Qore Technologies, s.r.o.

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
#! Runs the PDF operations of the module's actions in a child process with limits on memory and time
/** Decoding a PDF document can take any amount of memory and time, and the PDF libraries cannot be interrupted while
    they decode, so the actions of this module (and @ref PdfLimits::extractText()) do their PDF work in a child
    process of their own, one for each operation:
    - the child is the %Qore interpreter of the calling process (or, if the calling process is not a %Qore
      interpreter, the first \c qore in \c PATH), with a fixed program of this module that may not use files, the
      network or processes; it gets the operation and the data of the request on its standard input and gives back
      the result on its standard output: no file is written for it, and it reads no file or location of the request
    - the data of a request are limited to @ref MaxInput "MaxInput": its files are counted by their sizes, and
      only regular files are read; its files and locations are read by the calling thread before the operation
      waits for a place, so that a slow file or location delays only its caller, and reading stops when the input
      of the operation exceeds @ref MaxInput "MaxInput"; each operation that reads its input or waits for a place
      holds up to @ref MaxInput "MaxInput" of files and locations that the module reads for it in the calling
      process, with no common limit for several operations; the data given in the request itself, and the data that
      code given to runWithInput() reads by other means, are counted only when the request is complete, before the
      operation waits for a place, so until then such an operation can hold more; the
      request may have only the fields of its operation, without its files, locations and outputs, and the child
      refuses them as well
    - its memory (its private writable memory, \c RLIMIT_DATA) is limited to @ref MaxMemory and its processor time
      to @ref MaxSeconds; once the operation has a place, it ends after at most @ref MaxSeconds (making the child's
      input, starting it, sending the input and receiving the result included): the child is then killed; the
      operation of a cancelled thread (\c cancel_thread()) ends at once with version 2.5 or later of the \c process
      module, and at this deadline with an older one, and gives back its place, its key and the count of its input
      (also a cancelled thread inside callWithKey() gives back its key), except after a time limit of the sandbox
      that governs the calling code has run out, or while its memory limit is exceeded: Qore then raises the limit's
      exception again in the cleanup, and the place, the key and the count can stay taken until the process ends
    - at most @ref Places operations run at a time in a process; an operation waits at most @ref MaxWait for a place,
      and operations with the same key (for example one for each tenant) take at most one place together; a key
      limits only the places of its operations, not the input that they read
    - the child ends with the calling process, and it inherits none of its descriptors except its standard input,
      output and error
    - it is never done in the calling process instead: if the child cannot be started, the operation is refused

    The files and locations of a request (its input and output) are read and written by the calling process, as
    the calling code may, before and after the child runs; the child only decodes and encodes data.

    An operation that exceeds a limit, or that cannot be done in a child, is refused with a \c PDF-LIMIT-ERROR
    exception, whose \c arg is a hash with a \c reason:
    - @ref ReasonTooLarge "too-large": the input is larger than @ref MaxInput, the document needs more memory than
      @ref MaxMemory, has more pages than @ref MaxPages, gives more text than @ref MaxText, would render to a larger
      bitmap than @ref MaxPixels or @ref MaxDpi, or gives a result larger than @ref MaxOutput
    - @ref ReasonTimeout "timeout": the operation took longer than @ref MaxSeconds after it had a place
    - @ref ReasonBusy "busy": no place was free within @ref MaxWait; the operation can be tried again later
    - @ref ReasonNotConfigured "not-configured": the child process cannot be started (no %Qore program, or this
      module was first loaded by restricted code, which cannot start processes)
    - @ref ReasonFailed "failed": the child ended without a result, for example because the decoder crashed

    The limits are fixed.  The memory limit is enforced on Linux; on macOS, which does not enforce \c RLIMIT_DATA,
    the limits on pages, text, resolution, pixels and the result, the deadline and the processor time limit hold.

    @since PdfDataProvider 1.2
*/
public class PdfLimits {
    public {
        #! The error code of a refused operation
        const Error = "PDF-LIMIT-ERROR";

        #! The document or its result exceeds a limit
        const ReasonTooLarge = "too-large";
        #! The operation took too long
        const ReasonTimeout = "timeout";
        #! No place was free: try again later
        const ReasonBusy = "busy";
        #! The child process cannot be started
        const ReasonNotConfigured = "not-configured";
        #! The child process ended without a result
        const ReasonFailed = "failed";

        #! The memory (the private writable memory) of the child process in bytes
        const MaxMemory = 1024 * 1024 * 1024;
        #! The time of an operation in seconds, and the processor time of its child
        const MaxSeconds = 60;
        #! The operations that run at a time in a process
        const Places = 2;
        #! The longest wait for a place
        const MaxWait = 30s;
        #! How long an operation that ends waits for the end of the child that it killed
        /** The operation then goes on; the object of the child process waits for the end of the child when it is
            destroyed, so a child that \c SIGKILL does not end at once (for example in an uninterruptible system call)
            still delays the end of the operation until it ends.
        */
        const KillWait = 10s;
        #! The most pages of a document whose text is extracted with extractText()
        const MaxPages = 2000;
        #! The most text in bytes that extractText() returns
        const MaxText = 10 * 1024 * 1024;
        #! The largest result of an operation in bytes
        const MaxOutput = 512 * 1024 * 1024;
        #! The most bytes of data that an operation is given (its documents, images, fonts and other data together)
        /** A file is checked before it is read, and the data of a request before it waits for a place.
        */
        const MaxInput = 256 * 1024 * 1024;
        #! The highest resolution of a rendered page
        const MaxDpi = 600;
        #! The most pixels of a rendered page
        const MaxPixels = 40000000;
        #! The size of the trailer that ends the output of the child
        const TrailerSize = 36;

        #! The fields of a request that the child of no operation takes: the calling process reads and writes them
        const TopRefused = ("input_path", "output_path", "output_location", "output_dir", "overwrite", "return_data",
            "image_path", "font_path", "certificate_path", "private_key_path");

        #! The fields of the hashes in a request that the child takes in none (ex: in an image specification)
        /** A \c "location" in a hash is the signing location of a signature (text), not the location of a file.
        */
        const NestedRefused = {
            "input_path": True, "output_path": True, "output_location": True, "output_dir": True,
            "image_path": True, "font_path": True, "certificate_path": True, "private_key_path": True,
        };

        #! The fields of a request whose keys are names from the document (ex: the names of form fields)
        const DocumentNameFields = {"form_data": True};

        #! The arguments of the child process: its program may not use files, the network or processes
        const ChildArgs = ("-pno-filesystem", "-pno-network", "-pno-external-process", "-pno-process-control",
            "-l", "PdfDataProvider", "-e", "PdfDataProvider::PdfLimits::childMain();");
    }

    private:internal {
        #! The errors of a calling thread that is stopped (cancelled, interrupted or out of a sandbox limit): they pass
        #! as they are, and are never reported as a reason of the operation
        const StopErrors = ("THREAD-CANCELLED", "PROGRAM-INTERRUPTED", "SANDBOX-TIMEOUT", "SANDBOX-MEMORY-LIMIT",
            "SANDBOX-ISOLATION-ERROR", "STACK-LIMIT-EXCEEDED", "SANDBOX-ERROR");

        #! True in the child process
        static bool child = False;

        #! The capability that starts the child, made when the module is loaded
        static *code launch;

        static Mutex lck();
        static Condition cond();
        #! signalled when a child process is started
        static Condition started_cond();
        static int used = 0;
        static hash<string, bool> held_keys = {};
        #! the child processes started in this process
        static int started = 0;
        #! the fields that the child of each operation takes, by operation
        static hash<string, hash<string, bool>> allowed_keys = {};
        #! the keys that callWithKey() gave, by thread
        static hash<string, string> thread_keys = {};
    }

    #! Makes the capability that starts the child; called once, when the module is loaded
    /** The capability can only be made by code that is not restricted: if restricted code loads this module first,
        there is none, and every operation is refused with @ref ReasonNotConfigured.
    */
    static setup() {
        if (launch) {
            return;
        }
        try {
            launch = SandboxManager::createSystemPolicyCall(\PdfLimits::runChild(), DOM_EXTERNAL_PROCESS);
        } catch (hash<ExceptionInfo> ex) {
            # restricted code loaded the module: no child can be started for any caller
        }
    }

    #! Runs code with the key of its PDF operations
    /** The places that operations with the same key take together are limited to one (see @ref PdfLimits): a host
        gives the key of a tenant here around the code that it runs for the tenant.  The key that an outer call gave
        holds: code that runs inside can give the same key again, or none, but another key is refused, here and by
        the operations (an empty string and \c "0" are keys as well).

        @param key the key
        @param call the code to run
        @param ... the code's arguments

        @return the code's return value

        @throw PERMISSION-DENIED an outer call gave another key
    */
    static auto callWithKey(string key, code call, ...) {
        int tid = gettid();
        # gives the key back when the call ends, also when its thread is cancelled (see PdfLimitsCleanup)
        *PdfLimitsCleanup unset;
        {
            lck.lock();
            on_exit lck.unlock();
            if (!exists thread_keys{tid}) {
                thread_keys{tid} = key;
                unset = new PdfLimitsCleanup(sub () {
                    lck.lock();
                    on_exit lck.unlock();
                    remove thread_keys{tid};
                });
            } else if (thread_keys{tid} != key) {
                throw "PERMISSION-DENIED", "code inside PdfLimits::callWithKey() cannot give its PDF operations "
                    "another key";
            }
        }
        return call_function_args(call, argv);
    }

    #! Returns the key of the current thread's PDF operations, if callWithKey() gave one
    static *string getKey() {
        lck.lock();
        on_exit lck.unlock();
        return thread_keys{gettid()};
    }

    #! Returns the program, arguments and process options of the child process
    /** @return a hash with \c qore (the %Qore program), \c args (its arguments) and \c options (the options of the
        \c Process, with the limits of the child)

        @throw PDF-LIMIT-ERROR no %Qore program was found
    */
    static hash<auto> getChildCommand() {
        return PdfLimits::command();
    }

    #! Waits until at least the given number of operations hold places, or until the time is over
    /** @param count the number of operations
        @param max_wait the longest wait

        @return @ref True if \a count operations hold places, @ref False if the time ran out
    */
    static bool waitForOperations(int count, timeout max_wait) {
        date end = now_us() + milliseconds(max_wait);
        lck.lock();
        on_exit lck.unlock();
        while (used < count) {
            int left = PdfLimits::msLeft(end);
            if (!left) {
                return False;
            }
            cond.wait(lck, left);
        }
        return True;
    }

    #! Returns @ref True if an error stops the calling thread: it is cancelled, interrupted or out of a sandbox limit
    /** Such an error passes through the module as it is, and is never reported as a reason of an operation.

        @param err the error code

        @since PdfDataProvider 1.2
    */
    static bool isStopError(string err) {
        return inlist(err, StopErrors);
    }

    #! Returns the number of child processes that operations started in this process
    static int getStartedCount() {
        lck.lock();
        on_exit lck.unlock();
        return started;
    }

    #! Waits until operations of this process have started at least \a count child processes
    /** @param count the number of child processes
        @param timeout_ms the longest wait

        @return @ref True if \a count child processes were started, @ref False if the wait timed out
    */
    static bool waitStartedCount(int count, timeout timeout_ms) {
        date end = now_us() + milliseconds(timeout_ms);
        lck.lock();
        on_exit lck.unlock();
        while (started < count) {
            int left = PdfLimits::msLeft(end);
            if (!left || started_cond.wait(lck, left)) {
                return started >= count;
            }
        }
        return True;
    }

    #! Returns @ref True in the child process, where the operations run directly
    static bool inChild() {
        return child;
    }

    #! Returns the text of every page of a PDF document, extracted in a child process with limits
    /** @param data the document
        @param key the caller's key, if any: operations with the same key take at most one place together (see
        @ref PdfLimits); inside callWithKey(), only its key or none

        @throw PERMISSION-DENIED \a key is not the key given by callWithKey()
        @return a list with one hash for each page: \c page (one-based) and \c text

        @throw PDF-LIMIT-ERROR a limit was exceeded, or the child process cannot be started; see @ref PdfLimits
        @throw PDF-ERROR the document cannot be read
    */
    static list<hash<auto>> extractText(binary data, *string key) {
        return PdfLimits::run("text", {"data": data}, key);
    }

    #! Runs an operation of the module in a child process with limits and returns its result
    /** The request is checked before the operation waits for a place, and before any process is started: it may
        have only the fields of the operation's request, without its files, locations and outputs (also in nested
        hashes, ex: an image or font specification), as the calling process reads and writes them; its data are
        limited to @ref MaxInput.

        @param operation the name of the operation
        @param request the operation's request, with data only
        @param key the caller's key, if any; inside callWithKey(), only its key or none

        @return the operation's result

        @throw PDF-LIMIT-ERROR a limit was exceeded, or the child process cannot be started; see @ref PdfLimits
        @throw PERMISSION-DENIED the request has a field that the operation's child is not given, or \a key is not
        the key given by callWithKey()
    */
    static auto run(string operation, hash<auto> request, *string key) {
        key = PdfLimits::threadKey(key);
        if (child) {
            return PdfLimits::runOperation(operation, request);
        }
        # the request is checked before the operation waits for a place, and before any process is started
        PdfLimits::checkRequest(operation, request);
        return PdfLimits::runIntern(operation, auto sub () { return request; }, key);
    }

    #! Runs an operation of the module in a child process with limits, with a request made by the calling thread
    /** The request is made by \a build in the calling thread before the operation waits for a place, so that a
        slow file or location delays only its caller; it is then checked as by run(), and its data are limited to
        @ref MaxInput.  \a build is not limited in time; the deadline starts once the operation has a place.

        @param operation the name of the operation
        @param build the code that makes the operation's request, with data only (it reads the files and locations of
        the caller's request)
        @param key the caller's key, if any

        @return the operation's result

        @throw PDF-LIMIT-ERROR a limit was exceeded, or the child process cannot be started; see @ref PdfLimits
        @throw PERMISSION-DENIED the request has a field that the operation's child is not given, or \a key is not
        the key given by callWithKey()
    */
    static auto runWithInput(string operation, code build, *string key) {
        key = PdfLimits::threadKey(key);
        if (child) {
            return PdfLimits::runOperation(operation, build());
        }
        return PdfLimits::runIntern(operation, build, key);
    }

    #! Runs an operation in a child process once it has a place
    private:internal static auto runIntern(string operation, code build, *string key) {
        *code start = launch;
        if (!start) {
            PdfLimits::refuse(ReasonNotConfigured, "the PDF operation cannot be done: its child process cannot be "
                "started in this process");
        }
        # the input is read in the calling thread before the operation waits for a place, so that a slow file or
        # location delays only its caller and holds no place
        hash<auto> request = build();
        PdfLimits::checkRequest(operation, request);
        # the place is given back when the operation ends, also when its thread is cancelled
        PdfLimitsCleanup place = PdfLimits::acquire(key);
        # the deadline covers everything that holds the place: making the child's input, the start of the child,
        # sending its input, its work, reading its result and its end
        date end = now_us() + seconds(MaxSeconds);
        binary input = Serializable::serialize({"operation": operation, "request": request});
        binary output = start(input, end);
        *binary data = PdfLimits::result(output);
        if (!data) {
            PdfLimits::refuse(ReasonFailed, "the PDF operation ended without a result");
        }
        hash<auto> rv;
        try {
            rv = Serializable::deserialize(data);
        } catch (hash<ExceptionInfo> ex) {
            # a cancellation, an interrupt or a sandbox limit of the calling thread is not about the result
            if (inlist(ex.err, StopErrors)) {
                rethrow;
            }
            PdfLimits::refuse(ReasonFailed, "the PDF operation ended without a result");
        }
        if (rv.error) {
            throw rv.error.err, rv.error.desc, rv.error.arg;
        }
        return rv.result;
    }

    #! Returns the key of an operation: the key given by callWithKey(), which another key cannot replace
    private:internal static *string threadKey(*string key) {
        *string thread_key = PdfLimits::getKey();
        if (!exists thread_key) {
            return key;
        }
        if (exists key && key != thread_key) {
            throw "PERMISSION-DENIED", "code inside PdfLimits::callWithKey() cannot give its PDF operations another "
                "key";
        }
        return thread_key;
    }

    #! Checks the request of an operation before its child is started: only the fields of the operation, with data
    /** Refuses a field that is not a field of the operation's request, a field of a file, location or output (the
        calling process reads and writes them), and data larger than @ref MaxInput.
    */
    private:internal static checkRequest(string operation, hash<auto> request) {
        hash<string, bool> allowed = PdfLimits::allowedKeys(operation);
        foreach string key in (keys request) {
            if (!allowed{key}) {
                throw "PERMISSION-DENIED", sprintf("the %y field cannot be given to the child process of the PDF "
                    "operation %y: it takes the fields of the operation with data, and the calling process reads "
                    "and writes its files and locations", key, operation);
            }
            # the keys of the form data are the names of the document's fields, not fields of the request
            if (!DocumentNameFields{key}) {
                PdfLimits::checkNested(operation, key, request{key});
            }
        }
        if (PdfLimits::dataSize(request) > MaxInput) {
            PdfLimits::refuse(ReasonTooLarge, sprintf("the input of the PDF operation exceeds %d bytes", MaxInput));
        }
    }

    #! Refuses the fields of files and locations in the hashes of a request (ex: an image or font specification)
    private:internal static checkNested(string operation, string field, auto value) {
        switch (value.typeCode()) {
            case NT_HASH:
                foreach string key in (keys value) {
                    if (NestedRefused{key}) {
                        throw "PERMISSION-DENIED", sprintf("the %y field cannot be given to the child process of "
                            "the PDF operation %y: the calling process reads its files and locations", field + "."
                            + key, operation);
                    }
                    PdfLimits::checkNested(operation, field + "." + key, value{key});
                }
                break;
            case NT_LIST:
                foreach auto v in (value) {
                    PdfLimits::checkNested(operation, field + "[]", v);
                }
                break;
        }
    }

    #! Returns the fields that the child of an operation takes
    private:internal static hash<string, bool> allowedKeys(string operation) {
        {
            lck.lock();
            on_exit lck.unlock();
            if (*hash<string, bool> rv = allowed_keys{operation}) {
                return rv;
            }
        }
        hash<string, bool> rv;
        switch (operation) {
            case "text":
                rv = {"data": True};
                break;
            case "process-id":
                rv = {};
                break;
            default: {
                *AbstractDataProvider provider = PdfLimits::getProvider(operation);
                if (!provider) {
                    throw "PDF-ERROR", sprintf("unknown PDF operation %y", operation);
                }
                rv = map {$1: True}, keys provider.getRequestType().getFields();
                rv.data = True;
                rv -= TopRefused;
                # the "location" of a signature is its signing location (text), not the location of a file
                if (operation != "sign") {
                    remove rv.location;
                }
            }
        }
        lck.lock();
        on_exit lck.unlock();
        allowed_keys{operation} = rv;
        return rv;
    }

    #! Returns a data provider of an operation, for its request type
    private:internal static *AbstractDataProvider getProvider(string operation) {
        switch (operation) {
            case "document-info": return new PdfDocumentInfoDataProvider();
            case "extract-text": return new PdfExtractTextDataProvider();
            case "render-page": return new PdfRenderPageDataProvider();
            case "merge": return new PdfMergeDocumentDataProvider();
            case "split": return new PdfSplitDocumentDataProvider();
            case "rotate": return new PdfRotatePagesDataProvider();
            case "set-metadata": return new PdfSetMetadataDataProvider();
            case "create-document": return new PdfCreateDocumentDataProvider();
            case "add-image": return new PdfAddImageDataProvider();
            case "add-text": return new PdfAddTextDataProvider();
            case "add-watermark": return new PdfAddWatermarkDataProvider();
            case "add-signature-field": return new PdfAddSignatureFieldDataProvider();
            case "create-signature-field": return new PdfCreateDigitalSignatureFieldDataProvider();
            case "create-form-field": return new PdfCreateFormFieldDataProvider();
            case "fill-form": return new PdfFillFormDataProvider();
            case "get-form-data": return new PdfGetFormDataDataProvider();
            case "list-form-fields": return new PdfListFormFieldsDataProvider();
            case "encrypt": return new PdfEncryptDataProvider();
            case "decrypt": return new PdfDecryptDataProvider();
            case "get-encryption-info": return new PdfGetEncryptionInfoDataProvider();
            case "sign": return new PdfSignDataProvider();
            case "list-signatures": return new PdfListSignaturesDataProvider();
        }
    }

    #! Returns True if this process is a child process of a PDF operation: its command line is the child's
    private:internal static bool isChildProcess() {
        list<string> cmd = QORE_ARGV;
        if (cmd.size() != ChildArgs.size() + 1) {
            return False;
        }
        for (int i = 0; i < ChildArgs.size(); ++i) {
            if (cmd[i + 1] != ChildArgs[i]) {
                return False;
            }
        }
        return True;
    }

    #! Throws the module's error for a refused operation
    static refuse(string reason, string desc) {
        throw Error, desc, {"reason": reason};
    }

    #! The program of the child: runs one operation given on standard input and writes its result to standard output
    /** Runs only as the program of a child process that this module started: a process whose command line is the
        child's (@ref getChildCommand()); in any other process the call is refused and changes nothing.

        @throw PERMISSION-DENIED the process is not a child process of a PDF operation
    */
    static childMain() {
        # the command line of a process cannot be changed by code in it (each Program has its own QORE_ARGV), so a
        # call in another process, also by restricted code, cannot make it a child
        if (!PdfLimits::isChildProcess()) {
            throw "PERMISSION-DENIED", "PdfLimits::childMain() runs only as the program of the child process of a "
                "PDF operation";
        }
        child = True;
        hash<auto> rv;
        try {
            hash<auto> input = Serializable::deserialize(stdin.readBinary(-1));
            rv.result = PdfLimits::runOperation(input.operation, input.request);
        } catch (hash<ExceptionInfo> ex) {
            if (ex.err == "MEMORY-ALLOCATION-ERROR") {
                # the memory limit of the child
                ex = <ExceptionInfo>{
                    "err": Error,
                    "desc": "the PDF operation needs more memory than the limit",
                    "arg": {"reason": ReasonTooLarge},
                };
            }
            # the values of the error have different types: a literal would narrow the value type to string
            hash<auto> error = {};
            error.err = ex.err;
            error.desc = ex.desc;
            rv.error = error;
            if (exists ex.arg) {
                try {
                    Serializable::serialize(ex.arg);
                    rv.error.arg = ex.arg;
                } catch (hash<ExceptionInfo> ex1) {
                    # an argument that cannot be serialized is left out
                }
            }
        }
        binary output = Serializable::serialize(rv);
        if (output.size() > MaxOutput) {
            output = Serializable::serialize({"error": {"err": Error, "desc": "the result of the PDF operation "
                "exceeds the limit", "arg": {"reason": ReasonTooLarge}}});
        }
        # the libraries can write to standard output (the log of PoDoFo, which can have text of the document):
        # the result is found at the end, before a trailer with its size that is written last
        stdout.write(output);
        stdout.write(binary(PdfLimits::trailer(output.size())));
        stdout.sync();
    }

    #! Returns the trailer that ends the output of the child
    private:internal static string trailer(int size) {
        string rv = sprintf("\nQORE-PDF-RESULT %018d\n", size);
        @assert(rv.size() == TrailerSize);
        return rv;
    }

    #! Returns the result from the output of the child, or @ref nothing if it has none
    private:internal static *binary result(binary output) {
        int size = output.size();
        if (size < TrailerSize) {
            return;
        }
        string tail = output.substr(size - TrailerSize).toString();
        *list<string> m = (tail =~ x/^\nQORE-PDF-RESULT ([0-9]{18})\n$/);
        if (!m) {
            return;
        }
        int len = m[0].toInt();
        if (len > size - TrailerSize) {
            return;
        }
        return output.substr(size - TrailerSize - len, len);
    }

    #! Runs an operation given by its name; the child runs only these
    private:internal static auto runOperation(string operation, hash<auto> request) {
        switch (operation) {
            case "text": return PdfLimits::extractTextIntern(request);
            # the process that runs the operations: the child
            case "process-id": return getpid();
            case "document-info": return PdfDocumentInfoDataProvider::compute(request);
            case "extract-text": return PdfExtractTextDataProvider::compute(request);
            case "render-page": return PdfRenderPageDataProvider::compute(request);
            case "merge": return PdfMergeDocumentDataProvider::compute(request);
            case "split": return PdfSplitDocumentDataProvider::compute(request);
            case "rotate": return PdfRotatePagesDataProvider::compute(request);
            case "set-metadata": return PdfSetMetadataDataProvider::compute(request);
            case "create-document": return PdfCreateDocumentDataProvider::compute(request);
            case "add-image": return PdfAddImageDataProvider::compute(request);
            case "add-text": return PdfAddTextDataProvider::compute(request);
            case "add-watermark": return PdfAddWatermarkDataProvider::compute(request);
            case "add-signature-field": return PdfAddSignatureFieldDataProvider::compute(request);
            case "create-signature-field": return PdfCreateDigitalSignatureFieldDataProvider::compute(request);
            case "create-form-field": return PdfCreateFormFieldDataProvider::compute(request);
            case "fill-form": return PdfFillFormDataProvider::compute(request);
            case "get-form-data": return PdfGetFormDataDataProvider::compute(request);
            case "list-form-fields": return PdfListFormFieldsDataProvider::compute(request);
            case "encrypt": return PdfEncryptDataProvider::compute(request);
            case "decrypt": return PdfDecryptDataProvider::compute(request);
            case "get-encryption-info": return PdfGetEncryptionInfoDataProvider::compute(request);
            case "sign": return PdfSignDataProvider::compute(request);
            case "list-signatures": return PdfListSignaturesDataProvider::compute(request);
        }
        throw "PDF-ERROR", sprintf("unknown PDF operation %y", operation);
    }

    #! The text of every page; runs in the child
    private:internal static list<hash<auto>> extractTextIntern(hash<auto> request) {
        if (!PdfRenderer::isAvailable()) {
            throw "PDF-ERROR", "PDFium support is not available";
        }
        binary data = request.data;
        PdfDocument doc(data);
        int pages = doc.pageCount();
        if (pages > MaxPages) {
            PdfLimits::refuse(ReasonTooLarge, sprintf("the document has more than %d pages", MaxPages));
        }
        list<hash<auto>> rv = ();
        int size = 0;
        for (int i = 0; i < pages; ++i) {
            string text = PdfRenderer::extractTextFromData(data, i);
            size += text.size();
            if (size > MaxText) {
                PdfLimits::refuse(ReasonTooLarge, sprintf("the text of the document exceeds %d bytes", MaxText));
            }
            push rv, {"page": i + 1, "text": text};
        }
        return rv;
    }

    #! Returns the bytes of binary and string data in a value, in all of its hashes and lists
    private:internal static int dataSize(auto value) {
        switch (value.typeCode()) {
            case NT_BINARY:
            case NT_STRING:
                return value.size();
            case NT_HASH: {
                int size = 0;
                foreach string k in (keys value) {
                    size += PdfLimits::dataSize(value{k});
                }
                return size;
            }
            case NT_LIST: {
                int size = 0;
                foreach auto v in (value) {
                    size += PdfLimits::dataSize(v);
                }
                return size;
            }
        }
        return 0;
    }

    #! Waits for a place; with a key, for a place that no other operation with the same key holds
    /** @return the object that gives the place back when it is destroyed; it is made while the lock is held, so that
        no cancellation can come between taking the place and the object that gives it back
    */
    private:internal static PdfLimitsCleanup acquire(*string key) {
        date end = now_us() + MaxWait;
        lck.lock();
        on_exit lck.unlock();
        while (used >= Places || (exists key && held_keys{key})) {
            int left = PdfLimits::msLeft(end);
            if (!left) {
                PdfLimits::refuse(ReasonBusy, "no place is free for the PDF operation: try again later");
            }
            cond.wait(lck, left);
        }
        ++used;
        if (exists key) {
            held_keys{key} = True;
        }
        # for waitForOperations()
        cond.broadcast();
        return new PdfLimitsCleanup(sub () { PdfLimits::release(key); });
    }

    #! Releases a place; called only by the object that acquire() returns, when it is destroyed
    private:internal static release(*string key) {
        lck.lock();
        on_exit lck.unlock();
        --used;
        if (exists key) {
            remove held_keys{key};
        }
        cond.broadcast();
    }

    #! Returns the milliseconds left until a time, rounded up: 0 only when the time has come
    private:internal static int msLeft(date end) {
        int us = (end - now_us()).durationMicroseconds();
        return us <= 0 ? 0 : (us + 999) / 1000;
    }

    #! Returns the directories that the child loads this module and its native module from, first
    private:internal static list<string> moduleDirs() {
        list<string> rv = ();
        hash<auto> mods = get_module_hash();
        foreach string name in (("PdfDataProvider", "pdf")) {
            *string file = mods{name}.filename;
            if (!file) {
                continue;
            }
            string dir = dirname(file);
            # a module in a directory of its own is found in the directory above it
            if (basename(dir) == name) {
                dir = dirname(dir);
            }
            if (!inlist(dir, rv)) {
                push rv, dir;
            }
        }
        return rv;
    }

    #! Returns the program and environment of the child
    private:internal static hash<auto> command() {
        *string qore;
        if (is_file("/proc/self/exe")) {
            string exe = realpath("/proc/self/exe");
            # the running program is a Qore interpreter, not a program that embeds the Qore library or a tool that
            # runs the interpreter (such as valgrind)
            if (basename(exe) =~ /^qore(-[0-9][0-9.]*)?$/) {
                qore = exe;
            }
        }
        if (!qore) {
            qore = Process::searchPath("qore");
        }
        if (!qore) {
            PdfLimits::refuse(ReasonNotConfigured, "the PDF operation cannot be done: no Qore program was found for "
                "its child process");
        }
        list<string> dirs = PdfLimits::moduleDirs();
        if (ENV.QORE_MODULE_DIR) {
            dirs += ENV.QORE_MODULE_DIR.split(PathSep);
        }
        hash<string, string> env = {
            "PATH": "/usr/bin:/bin",
            "QORE_MODULE_DIR": dirs.join(PathSep),
        };
        # the libraries of a build that is not installed
        foreach string var in (("LD_LIBRARY_PATH", "DYLD_LIBRARY_PATH")) {
            if (ENV{var}) {
                env{var} = ENV{var};
            }
        }
        return {
            "qore": qore,
            # the child's code may not use files, the network or processes: it works on the data of its input only
            "args": ChildArgs,
            "options": {
                "env": env,
                # the child ends with this process
                "kill_on_parent_exit": True,
                "limits": {
                    # the data segment (the private writable memory), not the address space: PDFium reserves a
                    # large address space when it starts, which uses no memory
                    "data": MaxMemory,
                    "cpu": MaxSeconds,
                    "core": 0,
                },
            },
        };
    }

    #! Starts the child, gives it the input and returns its output; runs in the capability made by setup()
    private:internal static binary runChild(binary input, date end) {
        # the input is fed to the child and its output collected by the Process's own threads, in chunks: neither goes
        # through a buffer of the Process, and the deadline below covers both
        PdfLimitsOutputStream out(MaxOutput + TrailerSize);
        Process p;
        try {
            hash<auto> cmd = PdfLimits::command();
            p = new Process(cmd.qore, cmd.args, cmd.options + {
                "stdin": new BinaryInputStream(input),
                "stdout": out,
                # standard error is discarded as it is written: nothing of it is kept
                "stderr": new PdfLimitsDiscardStream(),
            });
        } catch (hash<ExceptionInfo> ex) {
            # the module's own refusals, and a cancellation, an interrupt or a sandbox limit of the calling thread, are
            # not about the child: they pass as they are
            if (inlist(ex.err, (Error,) + StopErrors)) {
                rethrow;
            }
            PdfLimits::refuse(ReasonNotConfigured, "the PDF operation cannot be done: its child process cannot be "
                "started");
        }
        # the child never outlives the operation, also when its thread is cancelled: terminate() sends SIGKILL; the
        # wait here is bounded by KillWait, but destroying the Process then waits for the child's end without a bound
        PdfLimitsCleanup end_child(sub () {
            if (p.running()) {
                p.terminate();
                p.wait(KillWait);
            }
        });
        {
            lck.lock();
            on_exit lck.unlock();
            ++started;
            started_cond.broadcast();
        }
        # the deadline was set before the child was started; the wait for a place is not part of it
        int left = PdfLimits::msLeft(end);
        if (!left || !p.wait(left)) {
            PdfLimits::refuse(ReasonTimeout, sprintf("the PDF operation took longer than %d seconds", MaxSeconds));
        }
        if (out.exceeded()) {
            PdfLimits::refuse(ReasonTooLarge, "the result of the PDF operation exceeds the limit");
        }
        *binary output = out.getData();
        if (!output) {
            # the processor time limit ends the child with SIGXCPU or SIGKILL
            if (p.signalled() && inlist(p.termSignal(), (SIGXCPU, SIGKILL))) {
                PdfLimits::refuse(ReasonTimeout, sprintf("the PDF operation took longer than %d seconds",
                    MaxSeconds));
            }
            PdfLimits::refuse(ReasonFailed, "the PDF operation ended without a result: the document may need more "
                "memory than the limit, or be damaged");
        }
        return output;
    }
}

#! Runs a cleanup of the module when it is destroyed, also on a thread that is cancelled or interrupted
/** The cleanups that give back a place, a key or an input count take a lock.  In an \c on_exit block, a lock on a
    thread with a pending cancellation raises \c THREAD-CANCELLED, and the rest of the cleanup is not done.  The
    destructor of a class of a module that trusted code loaded runs with thread cancellation and program interrupts
    deferred until it returns (qore#5634), so a cleanup done here completes after a cancellation or an interrupt.

    It does not complete when a sandbox limit (wall time, processor time, memory) of the calling thread has run out:
    %Qore checks the limits before that deferral, so the lock raises the limit's exception, and the place, the key or
    the count is kept until the process ends.  A cleanup that completes then needs a %Qore that lets trusted cleanup
    finish after a limit has run out.  Not public: no code outside the module makes one.
*/
class PdfLimitsCleanup {
    private:internal {
        code cleanup;
    }

    #! Creates the object with the cleanup that its destructor runs
    constructor(code cleanup) {
        self.cleanup = cleanup;
    }

    #! Runs the cleanup
    destructor() {
        cleanup();
    }
}

#! Keeps the standard output of the child process of a PDF operation, up to a limit
/** Written by the thread of the Process that reads the child's output.  Data beyond the limit are discarded, and
    the stream is then marked as exceeded.
*/
public class PdfLimitsOutputStream inherits OutputStream {
    private:internal {
        int max;
        int size = 0;
        bool over = False;
        list<binary> chunks = ();
        Mutex lck();
    }

    #! Creates the stream with the most bytes that it keeps
    constructor(int max) {
        self.max = max;
    }

    #! Keeps the data, unless the limit is exceeded
    write(binary data) {
        lck.lock();
        on_exit lck.unlock();
        if (over) {
            return;
        }
        if (size + data.size() > max) {
            over = True;
            chunks = ();
            return;
        }
        push chunks, data;
        size += data.size();
    }

    #! Does nothing
    close() {
    }

    #! Returns @ref True if the child wrote more than the limit
    bool exceeded() {
        lck.lock();
        on_exit lck.unlock();
        return over;
    }

    #! Returns the data written, or @ref nothing if none was written
    *binary getData() {
        lck.lock();
        on_exit lck.unlock();
        if (!chunks) {
            return;
        }
        binary rv = binary();
        map rv += $1, chunks;
        chunks = ();
        return rv;
    }
}

#! Discards the data written to it: the standard error of the child process of a PDF operation
class PdfLimitsDiscardStream inherits OutputStream {
    #! Discards the data
    write(binary data) {
    }

    #! Does nothing
    close() {
    }
}
}
