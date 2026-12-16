// OneScript: ./OInt/tools/http/Modules/internal/Classes/OPI_HTTPClient.os
// Lib: HTTP
// CLI: none
// Keywords: http, https

// DocsCategory: Exchange
// DocsNameRU: HTTP
// DocsNameEN: HTTP

// MIT License

// Copyright (c) 2023-2026 Anton Tsitavets

// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:

// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.

// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

// https://github.com/Bayselonarrend/OpenIntegrations

// BSLLS:Typo-off
// BSLLS:LatinAndCyrillicSymbolInWord-off
// BSLLS:IncorrectLineBreak-off
// BSLLS:NumberOfOptionalParams-off
// BSLLS:UsingServiceTag-off
// BSLLS:LineLength-off
// BSLLS:ExportVariables-off
// BSLLS:OneStatementPerLine-off
// BSLLS:MagicNumber-off
// BSLLS:CommonModuleNameClientServer-off
// BSLLS:NonStandardRegion-off

//@skip-check module-structure-top-region
//@skip-check module-structure-method-in-regions
//@skip-check wrong-string-literal-content
//@skip-check method-too-many-params
//@skip-check constructor-function-return-section
//@skip-check doc-comment-collection-item-type
//@skip-check object-module-export-variable

#Use "../../../../main"

// Processor

Var Initialized; // Flag indicating that the mandatory Initialize() function was called
Var Error Export; // Execution error flag to skip remaining actions in the chain
Var Log; // Array of messages about actions within the processing

// Request

Var Request; // HTTPRequest object
Var Connection; // HTTPConnection object
Var Settings; // Additional settings structure
Var Repeats; // Number of retries on error in complex requests

Var RequestURL; // Request URL
Var RequestServer; // Server from the request URL
Var RequestPort; // Port from the request URL or default
Var RequestAdress; // Path from the request URL
Var RequestUri; // Path with parameters without sections
Var RequestAdressFull; // Path with parameters and section from the request URL
Var RequestSection; // Section in the URL if present
Var RequestProtected; // HTTPS usage flag
Var RequestDomain; // Domain from the request URL

Var RequestMethod; // HTTP method used
Var RequestURLParams; // URL parameters structure
Var RequestBody; // Request body data
Var RequestBodyCollection; // Data of body in view of collection, if maybe
Var RequestBodyCurrentSend; // Part of the common body data for the current send
Var RequestHeaders; // Request headers mapping
Var RequestUser; // User for basic authorization
Var RequestPassword; // Password for basic authorization
Var RequestTimeout; // Request timeout
Var RequestProxy; // Request proxy settings
Var RequestOutputFile; // Path to the file for saving the request result
Var RequestBodyFile; // Path to the file with the request body
Var RequestBodyStream; // Request body stream
Var RequestReadBodyStream; // Reading stream for body binary data
Var RequestReadControl; // Number of bytes successfully sent
Var RequestDataWriter; // Request body data writing
Var RequestDataReader; // Reading request body data
Var RequestDataType; // MIME type for Content-Type
Var RequestCollectionProcessing; // View forming of body from RequestBodyCollection
Var RequestTypeSetManualy; // Flag to disable automatic Content-Type detection
Var RequestPartSize; // Part size for partial upload
Var BodyTemporaryFile; // Flag to delete the body file if it was created automatically

// Authorization

Var AuthType; // View authorization
Var AuthData; // Credentials structure
Var AuthUser; // User authorization
Var AuthPassword; // Password authorization
Var AuthNonceCount; // nonce count for Digest
Var AuthLastNonce; // last nonce for Digest
Var AuthDigestRepeat; // Repeat of request after Digest challenge alreadt completed

// Response

Var Response; // HTTPResponse object
Var ResponseStatusCode; // Response status code
Var ResponseHeaders; // Response headers mapping
Var AdvancedResponse; // Include code and headers in structure of response

// Multipart

Var Multipart; // Flag indicating the body is set in Multipart format
Var Boundary; // Boundary for separating body parts
Var LineSeparator; // Body line separator

#Region Public

#Region Initialization

// Initialize !NOCLI
// Initializes a new empty request
//
// Note:
// The function must be called first when creating a new processor object
// The URL can be set later using the `SetURL` function
//
// Parameters:
// URL - String - URL address for request - url
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function Initialize(Val URL = "") Export

    If ValueIsFilled(Initialized) Then
        ResetObjectFields();
    EndIf;

    Log = New Array;

    AddLog("Initialize: setting of default values");

    Initialized = True;
    Error       = False;

    RequestURLParams            = New Structure;
    RequestBody                 = Undefined;
    RequestCollectionProcessing = Undefined;
    RequestBodyCollection       = New Structure;
    RequestHeaders              = New Map;
    RequestTimeout              = 3600;
    RequestPartSize             = 5242880;
    RequestReadControl          = 0;
    Repeats                     = 0;

    AuthNonceCount   = 1;
    AuthLastNonce    = "";
    AuthDigestRepeat = False;

    RequestTypeSetManualy = False;

    BodyTemporaryFile = False;

    ResponseStatusCode = 0;
    ResponseHeaders    = New Map;
    AdvancedResponse   = False;

    Multipart = False;

    SetDefaultSettings();
    SetURL(URL);

    Return ЭтотОбъект;

EndFunction

// Set URL !NOCLI
// Sets the new request URL
//
// Parameters:
// URL - String - Request URL - url
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetURL(Val URL) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If ValueIsFilled(URL) Then

            AddLog("SetURL: setting the value");

            OPI_TypeConversion.GetLine(URL);
            OPI_Tools.RestoreEscapeSequences(URL);

            If GetSetting("URLencoding") Then
                EncodeURLInURL(URL);
            EndIf;

            RequestURL = URL;

        Else

            AddLog("SetURL: URL is empty - skip");

        EndIf;

        Return SplitURL();

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set URL params !NOCLI
// Sets a collection of query parameters in the URL
//
// Parameters:
// Value - Arbitrary - Structure or map of URL parameters - params
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetURLParams(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;
        If Not ValueIsFilled(Value) Then Value = New Structure; EndIf;

        AddLog("SetURLParams: parameter setting");

        ErrorText = "SetURLParams: the passed parameters are not a key/value collection";
        OPI_TypeConversion.GetKeyValueCollection(Value, ErrorText);

        RequestURLParams = OPI_Tools.CopyCollection(Value);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add URL parameter !NOCLI
// Adds a query parameter to the URL in the request
//
// Note:
// The parameter value will be converted to a string
//
// Parameters:
// Name        - String    - Request parameter key                         - key
// Value       - Arbitrary - Request parameter value                       - value
// IgnoreEmpty - Boolean   - Do not add parameter if empty value is passed - skipempty
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddURLParameter(Val Name, Val Value, Val IgnoreEmpty = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If Not ValueIsFilled(Name) Then
            AddLog("AddURLParameter: Empty key passed - skipping");
            Return ЭтотОбъект;
        EndIf;

        OPI_TypeConversion.GetBoolean(IgnoreEmpty);

        If IgnoreEmpty And Not ValueIsFilled(String(Value)) Then
            AddLog(StrTemplate("AddURLParameter: empty parameter ignored, key - %1", Name));
            Return ЭтотОбъект;
        EndIf;

        OPI_TypeConversion.GetLine(Name);

        AddLog(StrTemplate("AddURLParameter: adding parameter, key - %1", Name));

        RequestURLParams.Insert(Name, Value);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set response file
// Sets the file path to save the query result
//
// Parameters:
// Value - String - File path - filepath
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetResponseFile(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If Not ValueIsFilled(Value) Then
            RequestOutputFile = Undefined;
            AddLog("SetResponseFile: response file not specified - skip");
            Return ЭтотОбъект;
        EndIf;

        AddLog("SetResponseFile: setting the value");

        OPI_TypeConversion.GetLine(Value);
        RequestOutputFile = Value;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set data type !NOCLI
// Sets the Content-Type of the request
//
// Note:
// If the data type is not set manually, it will be matched during the process of setting the request body
//
// Parameters:
// Value - String - ContentType header value - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetDataType(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("SetDataType: setting the value");
        OPI_TypeConversion.GetLine(Value);

        RequestDataType       = Value;
        RequestTypeSetManualy = True;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set proxy !NOCLI
// Sets the proxy settings for the connection
//
// Parameters:
// Settings - InternetProxy - Proxy settings - proxy
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetProxy(Val Settings) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If TypeOf(Settings) = Type("InternetProxy") Then

            AddLog("SetProxy: setting the value");
            RequestProxy = Settings;

        Else
            Error("SetProxy: passed settings are not an object of the InternetProxy type");
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set timeout !NOCLI
// Sets the connection timeout
//
// Note:
// Default timeout is 3600 seconds
//
// Parameters:
// Value - Number - Connection timeout - value
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetTimeout(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetNumber(Value);

        If Value           = 0 Then
            AddLog("SetTimeout: incorrect value passed, timeout not changed");
        Else
            AddLog("SetTimeout: setting value");
            RequestTimeout = Value;
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Get log !NOCLI
// Gets the execution log
//
// Parameters:
// AsString - Boolean - Return the log as a string - string
//
// Returns:
// String, Array - Execution log
Function GetLog(Val AsString = False) Export

    OPI_TypeConversion.GetBoolean(AsString);

    If Not ValueIsFilled(Log) Then

        Return ?(AsString, "", New Array);

    Else

        Return ?(AsString, StrConcat(Log, Chars.LF), Log);

    EndIf;

EndFunction

#EndRegion

#Region Settings

// Use encoding !NOCLI
// Sets the encoding of the request body
//
// Note:
// UTF-8 is used by default
//
// Parameters:
// Encoding - String - Encoding name - enc
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function UseEncoding(Val Encoding) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("UseEncoding: setting the value");
        OPI_TypeConversion.GetLine(Encoding);

        SetSetting("EncodeRequestBody", Encoding);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Use Gzip compression !NOCLI
// Enables or disables the header for receiving data from the server in compressed form
//
// Note:
// By default, the response from the server is requested with gzip compression
//
// Parameters:
// Flag - Boolean - Flag for gzip using - gzip
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function UseGzipCompression(Val Flag) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("UseGzipCompression: setting the value");
        OPI_TypeConversion.GetBoolean(Flag);

        SetSetting("gzip", Flag);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Use body fields at OAuth !NOCLI
// Includes or excludes body fields when calculating the OAuth signature depending on server requirements
//
// Note:
// By default, the body data is used in the signature calculation if it was set using the `SetFormBody` function
//
// Parameters:
// Flag - Boolean - Flag to use body fields in OAuth signature calculation - use
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function UseBodyFiledsAtOAuth(Val Flag) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("UseBodyFiledsAtOAuth: setting the value");
        OPI_TypeConversion.GetBoolean(Flag);

        SetSetting("BodyFieldsAtOAuth", Flag);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Use URL encoding !NOCLI
// Enables or disables standard encoding of special characters in URLs
//
// Note:
// URL encoding is enabled by default
//
// Parameters:
// Flag - Boolean - Flag to use URL encoding - enc
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function UseURLEncoding(Val Flag) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("UseURLEncoding: setting the value");
        OPI_TypeConversion.GetBoolean(Flag);

        SetSetting("URLencoding", Flag);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Max attempts !NOCLI
// Sets the maximum number of retry attempts for sending a request in case of 5** codes or client internal errors
//
// Note:
// By default: `0`
//
// Parameters:
// Value - Number - Retry count - val
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function MaxAttempts(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("MaxAttempts: setting the value");

        OPI_TypeConversion.GetNumber(Value);
        SetSetting("MaxAttempts", Value);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Max redirects !NOCLI
// Sets the maximum number of allowed redirects
//
// Note:
// By default: `5`
//
// Parameters:
// Value - Number - Redirect count - val
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function MaxRedirects(Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("MaxRedirects: setting the value");

        OPI_TypeConversion.GetNumber(Value);
        SetSetting("MaxRedirects", Value);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Split arrays in URL
// Defines the representation of arrays in URL parameters: as a whole JSON array or separate parameters for each element
//
// Note:
// By default, arrays are interpreted as a single parameter with JSON array in value
// By default, square brackets to parameter keys are not set when array splitting is performed
//
// Parameters:
// Flag           - Boolean - Flag for dividing the array into individual URL parameters        - split
// SquareBrackets - Boolean - Add PHP style empty brackets to keys (key[]=value) if Flag = True - php
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SplitArraysInURL(Val Flag, Val SquareBrackets = Undefined) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("SplitArraysInURL: setting the value");
        OPI_TypeConversion.GetBoolean(Flag);

        If SquareBrackets <> Undefined Then

            AddLog("SplitArraysInURL: square brackets option setting");
            OPI_TypeConversion.GetBoolean(SquareBrackets);

            SetSetting("ArraysSquareBrackets", SquareBrackets);

        EndIf;

        SetSetting("SplitArrayParams", Flag);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Return settings
//
// Parameters:
// Filter - String, Array of String - Filter by setting name or names for retrieval - filter
//
// Returns:
// Arbitrary - Settings structure, specific setting value, or handler object (on error)
Function ReturnSettings(Val Filter = Undefined) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("ReturnSettings: getting the value");

        CurrentSettings = OPI_Tools.CopyCollection(Settings);

        If Filter <> Undefined Then

            OPI_TypeConversion.GetArray(Filter);

            If Filter.Count() = 1 Then

                CurrentSettings = OPI_Tools.GetOr(CurrentSettings, String(Filter[0]), Undefined);

            Else

                CurrentSettings = GetSettingsWithFilter(CurrentSettings, Filter);

            EndIf;

        EndIf;

        Return CurrentSettings;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

#EndRegion

#Region BodySet

// Set binary body !NOCLI
// Sets the request body from binary data, file or string (with conversion to binary data)
//
// Parameters:
// Data       - String, BinaryData - File, string, or request body data           - data
// SetIfEmpty - Boolean            - Sets the body even when empty data is passed - empty
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetBinaryBody(Val Data, Val SetIfEmpty = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        CancelMultipartBody();

        If Not RequestTypeSetManualy Then
            RequestDataType = "application/octet-stream";
        EndIf;

        OPI_TypeConversion.GetBinaryData(Data, True, False);
        OPI_TypeConversion.GetBoolean(SetIfEmpty);

        Data   = ?(Data = Undefined, GetBinaryDataFromString(""), Data);
        IsData = Data.Size() > 0;

        If IsData Or SetIfEmpty Then

            If Not IsData Then
                Data = GetBinaryDataFromString("");
            EndIf;

            AddLog("SetBinaryBody: beginning of body setting");
            SetBodyFromBinaryData(Data);
            AddLog(StrTemplate("SetBinaryBody: body set, size %1", RequestBody.Size()));

            RequestCollectionProcessing = Undefined;

        Else
            AddLog("SetBinaryBody: an empty body has been passed - skip");
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set string body !NOCLI
// Sets the body of the request from the string
//
// Parameters:
// Data     - String  - Request body data        - data
// WriteBOM - Boolean - True > BOM will be added - bom
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetStringBody(Val Data, Val WriteBOM = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        CancelMultipartBody();

        If Not ValueIsFilled(Data) Then
            AddLog("SetStringBody: no data - skip");
            Return ЭтотОбъект;
        EndIf;

        Encoding = GetSetting("EncodeRequestBody");

        OPI_TypeConversion.GetLine(Encoding);

        If Not RequestTypeSetManualy Then
          RequestDataType = StrTemplate("text/plain; charset=%1", Encoding);
        EndIf;

        AddLog("SetStringBody: beginning of body setting");
        SetBodyFromString(Data, WriteBOM);
        AddLog(StrTemplate("SetStringBody: body set, size %1", RequestBody.Size()));

        RequestCollectionProcessing = Undefined;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set JSON body !NOCLI
// Sets the body in JSON format from a suitable collection or string
//
// Parameters:
// Data - Arbitrary - String or collection to convert to JSON - data
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetJsonBody(Val Data) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        CancelMultipartBody();

        If Not ValueIsFilled(Data) Then
            AddLog("SetJsonBody: no data - skip");
            Return ЭтотОбъект;
        EndIf;

        AddLog("SetJsonBody: beginning of body setting");

        Success = False;
        OPI_TypeConversion.GetCollection(Data, , Success);

        If Success Then
            RequestBody           = Undefined;
            RequestBodyCollection = OPI_Tools.CopyCollection(Data);
        Else
            Return Error("SetJsonBody: the provided data is not valid JSON");
        EndIf;

        If Not RequestTypeSetManualy Then
            Encoding = GetSetting("EncodeRequestBody");
            RequestDataType = StrTemplate("application/json; charset=%1", Encoding);
        EndIf;

        RequestCollectionProcessing = "json";

        AddLog("SetJsonBody: body set");

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set Form body !NOCLI
// Sets the body to x-www-form-urlencoded from a collection of field values
//
// Parameters:
// Data - Arbitrary - KeyValue collection with form parameters - data
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - Set Form body
Function SetFormBody(Val Data) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        CancelMultipartBody();

        If Not ValueIsFilled(Data) Then
            AddLog("SetFormBody: no data - skip");
            Return ЭтотОбъект;
        EndIf;

        AddLog("SetFormBody: beginning of body setting");

        If Not RequestTypeSetManualy Then

            Encoding = GetSetting("EncodeRequestBody");
            RequestDataType = StrTemplate("application/x-www-form-urlencoded; charset=%1", Encoding);

        EndIf;

        OPI_TypeConversion.GetCollection(Data);

        If TypeOf(Data) = Type("Array") Then

            Data = Data[0];

            If Not TypeOf(Data) = Type("BinaryData") Then
                OPI_TypeConversion.GetLine(Data);
            EndIf;

            SetBodyFromString(Data);

        Else

            RequestBody                 = Undefined;
            RequestBodyCollection       = OPI_Tools.CopyCollection(Data);
            RequestCollectionProcessing = "form";

        EndIf;

        SetSetting("BodyFieldsAtOAuth", True);

        AddLog("SetFormBody: body set");

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Initialize JSON body !NOCLI
// Initializes the body with an empty JSON collection for further population
//
// Parameters:
// RootType - String - Type of root: Map, Structure, Array - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function InitializeJsonBody(Val RootType = "Map") Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(RootType);

        If RootType <> "Map"
            And RootType <> "Structure"
            And RootType <> "Array" Then

            Return Error("InitializeJsonBody: only Map, Structure, and Array types are available as values");

        EndIf;

        CancelMultipartBody();

        If Not RequestTypeSetManualy Then

            Encoding = GetSetting("EncodeRequestBody");
            RequestDataType = StrTemplate("application/json; charset=%1", Encoding);

        EndIf;

        AddLog("InitializeJsonBody: setting the root");

        RequestBody                 = Undefined;
        RequestBodyCollection       = New(RootType);
        RequestCollectionProcessing = "json";

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Initialize Form body !NOCLI
// Initializes the body with an empty x-www-form-urlencoded collection for further population
//
// Parameters:
// RootType - String - Type of root: Map, Structure - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function InitializeFormBody(Val RootType = "Map") Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(RootType);

        If RootType <> "Map"
            And RootType <> "Structure" Then

            Return Error("InitializeFormBody: only Map, Structure, and Array types are available as values");

        EndIf;

        CancelMultipartBody();

        If Not RequestTypeSetManualy Then

            Encoding = GetSetting("EncodeRequestBody");
            RequestDataType = StrTemplate("application/x-www-form-urlencoded; charset=%1", Encoding);

        EndIf;

        AddLog("InitializeFormBody: setting the root");

        RequestBody                 = Undefined;
        RequestBodyCollection       = New(RootType);
        RequestCollectionProcessing = "form";

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Insert body field !NOCLI
// Inserts a new field into the Form or Json body collection
//
// Parameters:
// FieldKey   - String    - Key of the inserted field                  - key
// FieldValue - Arbitrary - Field value                                - value
// ValeType   - String    - Type name for automatic conversion attempt - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function InsertBodyField(Val FieldKey, Val FieldValue, Val ValeType = Undefined) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If Not ValueIsFilled(RequestCollectionProcessing) Then
            Return Error("InsertBodyField: collection root was not initialized");
        EndIf;

        OPI_TypeConversion.GetLine(FieldKey);

        If StrFind(FieldKey, ".") > 0 Then

            FieldRoot  = StrSplit(FieldKey, ".", False);
            CurrentKey = FieldRoot[FieldRoot.UBound()];

            FieldRoot.Delete(FieldRoot.UBound());
            FieldRoot = StrConcat(FieldRoot, ".");

            CurrentCollection = Undefined;

            RootExists = OPI_Tools.CollectionFieldExists(RequestBodyCollection, FieldRoot, CurrentCollection);

            If Not RootExists Or Not OPI_Tools.ThisIsCollection(CurrentCollection, True) Then
                Return Error("InsertBodyField: place to insert not found or not a collection of key and value");
            EndIf;

        Else
            CurrentCollection = RequestBodyCollection;
            CurrentKey        = FieldKey;
        EndIf;

        AddLog("InsertBodyField: adding a value");

        OPI_Tools.AddField(CurrentKey, FieldValue, ValeType, CurrentCollection, True);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add value
// Adds a value to the Form or Json body array
//
// Parameters:
// FieldKey     - String    - Array field key. Empty for insertion at the root of the body - key
// ElementValue - Arbitrary - Value to be added to the end of the array                    - value
// ValeType     - String    - Type name for automatic conversion attempt                   - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddValue(Val FieldKey, Val ElementValue, Val ValeType = Undefined) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If Not ValueIsFilled(RequestCollectionProcessing) Then
            Return Error("AddValue: collection root was not initialized");
        EndIf;

        OPI_TypeConversion.GetLine(FieldKey);

        If Not ValueIsFilled(FieldKey) Then

            CurrentCollection = RequestBodyCollection;

        Else

            CurrentCollection = Undefined;
            RootExists        = OPI_Tools.CollectionFieldExists(RequestBodyCollection, FieldKey, CurrentCollection);

            If Not RootExists Then
                Return Error("AddValue: place to add not found");
            EndIf;

        EndIf;

        If TypeOf(CurrentCollection) <> Type("Array") Then
            Return Error("AddValue: place to add is not an array");
        EndIf;

        AddLog("AddValue: adding a value");

        OPI_Tools.AddElement(ElementValue, ValeType, CurrentCollection);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Start Multipart body !NOCLI
// Initializes writing data to the body in multipart format
//
// Note:
// The `AddMultipartFormDataFile` and `AddMultipartFormDataField` methods are used for further body formation
//
// Parameters:
// UseFile - Boolean - True > use a temporary file, False > form a body in memory - file
// View    - String  - Multipart data type: form data, related                    - type
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function StartMultipartBody(UseFile = True, Val View = "form-data") Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetBoolean(UseFile);
        OPI_TypeConversion.GetLine(View);

        Multipart     = True;
        Boundary      = StrReplace(String(New UUID), "-", "");
        LineSeparator = Chars.CR + Chars.LF;
        Encoding      = GetSetting("EncodeRequestBody");

        RequestDataType = StrTemplate("multipart/%1; boundary=%2", View, Boundary);
        RequestCollectionProcessing = Undefined;

        RequestBodyCollection = New Structure;

        If UseFile Then

            AddLog("StartMultipartBody: creating a temporary file");

            // BSLLS:MissingTemporaryFileDeletion-off

            //@skip-check missing-temporary-file-deletion
            RequestBodyFile = GetTempFileName();

            // BSLLS:MissingTemporaryFileDeletion-on

            BodyTemporaryFile = True;
            RequestDataWriter = New DataWriter(RequestBodyFile
                , Encoding
                , ByteOrder.LittleEndian
                , ""
                , False
                , ""
                , False);

        Else

            AddLog("StartMultipartBody: creating a stream in memory");

            RequestBodyStream = New MemoryStream();

            RequestDataWriter = New DataWriter(RequestBodyStream
                , Encoding
                , ByteOrder.LittleEndian
                , ""
                , ""
                , False);

        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add Multipart file !NOCLI
// Adds a file block to the multipart/form-data body
//
// Note:
// The Multipart record must first be initialized using the `StartMultipartBody` function
//
// Parameters:
// FieldName   - String             - Form field name                         - field
// FileName    - String             - File name with extension                - filename
// Data        - BinaryData, String - File data to be written                 - data
// DataType    - String             - MIME type of data                       - mime
// IgnoreEmpty - Boolean            - Do not add file if empty data is passed - skipempty
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddMultipartFormDataFile(Val FieldName
    , Val FileName
    , Val Data
    , Val DataType = ""
    , Val IgnoreEmpty = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;
        If Not Multipart Then Return Error("AddMultipartFile: Multipart record not initialized"); EndIf;

        OPI_TypeConversion.GetBinaryData(Data, True, True);
        OPI_TypeConversion.GetBoolean(IgnoreEmpty);

        If IgnoreEmpty And Data.Size() = 0 Then
            AddLog(StrTemplate("AddMultipartFormDataFile: empty file ignored, field %1", FieldName));
            Return ЭтотОбъект;
        EndIf;

        OPI_TypeConversion.GetLine(FieldName);
        OPI_TypeConversion.GetLine(FileName);

        AddLog("AddMultipartFile: writing the block header");

        Header = StrTemplate("Content-Disposition: form-data; name=""%1""; filename=""%2""", FieldName, FileName);

        RequestDataWriter.WriteLine("--" + Boundary + LineSeparator);
        RequestDataWriter.WriteLine(Header);
        RequestDataWriter.WriteLine(LineSeparator);

        If ValueIsFilled(DataType) Then
            RequestDataWriter.WriteLine("Content-Type: " + DataType);
        EndIf;

        RequestDataWriter.WriteLine(LineSeparator);
        RequestDataWriter.WriteLine(LineSeparator);

        AddLog("AddMultipartFile: data writing");

        WriteBinaryData(RequestDataWriter, Data);

        RequestDataWriter.WriteLine(LineSeparator);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add Multipart field !NOCLI
// Adds a form field to the multipart/form-data body
//
// Note:
// The Multipart record must first be initialized using the `StartMultipartBody` function
//
// Parameters:
// FieldName - String    - Form field name - field
// Value     - Arbitrary - Field value     - data
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddMultipartFormDataField(Val FieldName, Val Value) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;
        If Not Multipart Then Return Error("AddMultipartField: multipart record not initialized"); EndIf;

        ValeType = TypeOf(Value);

        AddLog("AddMultipartField: writing the block header");

        Header = StrTemplate("Content-Disposition: form-data; name=""%1""", FieldName);

        RequestDataWriter.WriteLine("--" + boundary + LineSeparator);
        RequestDataWriter.WriteLine(Header);
        RequestDataWriter.WriteLine(LineSeparator);
        RequestDataWriter.WriteLine(LineSeparator);

        AddLog("AddMultipartField: data writing");

        If ValeType = Type("Boolean") Then

            Value = ?(Value, "true", "false");
            RequestDataWriter.WriteLine(Value);
            RequestBodyCollection.Insert(FieldName, Value);

        ElsIf ValeType = Type("BinaryData") Then

            WriteBinaryData(RequestDataWriter, Value);

        Else

            OPI_TypeConversion.GetLine(Value);
            RequestDataWriter.WriteLine(Value);
            RequestBodyCollection.Insert(FieldName, Value);

        EndIf;

        RequestDataWriter.WriteLine(LineSeparator);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add data as Related !NOCLI
// Adds data to the multipart/related body
//
// Note:
// The Multipart record must first be initialized using the `StartMultipartBody` function
//
// Parameters:
// Data      - Arbitrary - Data to be written      - data
// DataType  - String    - MIME type of data       - mime
// ContentID - String    - Content ID, if required - cid
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddDataAsRelated(Val Data, Val DataType, Val ContentID = "") Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;
        If Not Multipart Then Return Error("AddFileAsRelated: multipart record not initialized"); EndIf;

        OPI_TypeConversion.GetLine(DataType);
        OPI_TypeConversion.GetLine(ContentID);
        OPI_TypeConversion.GetBinaryData(Data, True, False);

        AddLog("AddFileAsRelated: writing the block header");
        RequestDataWriter.WriteLine("--" + Boundary + LineSeparator);
        RequestDataWriter.WriteLine("Content-Type: " + DataType);

        If ValueIsFilled(ContentID) Then
            RequestDataWriter.WriteLine("Content-ID: " + ContentID);
        EndIf;

        RequestDataWriter.WriteLine(LineSeparator);
        RequestDataWriter.WriteLine(LineSeparator);

        AddLog("AddFileAsRelated: data writing");
        WriteBinaryData(RequestDataWriter, Data);
        RequestDataWriter.WriteLine(LineSeparator);
        RequestDataWriter.WriteLine(LineSeparator);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

#EndRegion

#Region HeadersSetting

// Set headers !NOCLI
// Sets a collection of query headers
//
// Parameters:
// Value       - Arbitrary - Structure or map of request headers                - headers
// FullReplace - Boolean   - Clears all previously added headers before setting - replace
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetHeaders(Val Value, Val FullReplace = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;
        If Not ValueIsFilled(Value) Then Value = New Map; EndIf;

        ErrorText = "SetHeaders: the passed parameters are not a key/value collection";
        OPI_TypeConversion.GetKeyValueCollection(Value, ErrorText);
        OPI_TypeConversion.GetBoolean(FullReplace);

        AddLog("SetHeaders: query header setting");

        If FullReplace Then
            RequestHeaders = Value;
        Else
            For Each RequestHeader In Value Do
                RequestHeaders.Insert(RequestHeader.Key, RequestHeader.Value);
            EndDo;
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add header !NOCLI
// Adds a header to the request header set
//
// Parameters:
// Name        - String  - Header key                                 - header
// Value       - String  - Header value                               - value
// IgnoreEmpty - Boolean - Do not add header if empty value is passed - skipempty
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddHeader(Val Name, Val Value, Val IgnoreEmpty = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If IgnoreEmpty And String(Value) = "" Then
            AddLog(StrTemplate("AddHeader: empty header ignored, key %1", Name));
            Return ЭтотОбъект;
        EndIf;

        If Not ValueIsFilled(Value) Then Value = New Map; EndIf;

        OPI_TypeConversion.GetLine(Name);
        OPI_TypeConversion.GetLine(Value);
        OPI_TypeConversion.GetBoolean(IgnoreEmpty);

        AddLog("AddHeader: header setting");

        RequestHeaders.Insert(Name, Value);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

#EndRegion

#Region Authorization

// Add Basic authorization !NOCLI
// Adds standard authorization by username and password
//
// Parameters:
// User     - String - Users name - user
// Password - String - Password   - pwd
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddBasicAuthorization(Val User, Val Password) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(User);
        OPI_TypeConversion.GetLine(Password);

        RequestUser     = User;
        RequestPassword = Password;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add Digest authorization !NOCLI
// Adds Digest authorization by user and password
//
// Parameters:
// User     - String - Users name - user
// Password - String - Password   - pwd
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddDigestAuthorization(Val User, Val Password) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(User);
        OPI_TypeConversion.GetLine(Password);

        AuthType         = "digest";
        AuthUser         = User;
        AuthPassword     = Password;
        AuthDigestRepeat = False;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add Bearer authorization
// Adds a request header for Bearer authorization
//
// Parameters:
// Token - String - Bearer token value - token
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddBearerAuthorization(Val Token) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(Token);

        AuthType = "bearer";
        AuthData = Token;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add AWS4 authorization !NOCLI
// Adds data for AWS4 authorization
//
// Parameters:
// AccessKey - String - Access key for authorization          - access
// SecretKey - String - Secret key for authorization          - secret
// Region    - String - Service region                        - region
// Service   - String - Type of service, if different from s3 - service
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddAWS4Authorization(Val AccessKey, Val SecretKey, Val Region, Val Service = "s3") Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        String_  = "String";
        AuthType = "aws4";

        AuthData = New Structure;
        OPI_Tools.AddField("AccessKey", AccessKey, String_, AuthData);
        OPI_Tools.AddField("SecretKey", SecretKey, String_, AuthData);
        OPI_Tools.AddField("Region"   , Region   , String_, AuthData);
        OPI_Tools.AddField("Service"  , Service  , String_, AuthData);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Add OAuth V1 authorization
// Adds data for OAuth v1 authorization
//
// Note:
// By default, HMAC-SHA256 is used to create the signature. To change the algorithm, you can use^^
// `SetOAuthV1Algorithm`
//
// Parameters:
// Token          - String - Token for authorization           - token
// Secret         - String - Secret for authorization          - secret
// ConsumerKey    - String - Consumer key for authorization    - ck
// ConsumerSecret - String - Consumer secret for authorization - cs
// Version        - String - API version                       - ver
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function AddOAuthV1Authorization(Val Token, Val Secret, Val ConsumerKey, Val ConsumerSecret, Val Version) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        String_  = "String";
        AuthType = "oauth1";

        AuthData = New Structure;
        OPI_Tools.AddField("OAuthToken"         , Token          , String_, AuthData);
        OPI_Tools.AddField("OAuthSecret"        , Secret         , String_, AuthData);
        OPI_Tools.AddField("OAuthConsumerKey"   , ConsumerKey    , String_, AuthData);
        OPI_Tools.AddField("OAuthConsumerSecret", ConsumerSecret , String_, AuthData);
        OPI_Tools.AddField("OAuthAlgorithm"     , "HMAC"         , String_, AuthData);
        OPI_Tools.AddField("OAuthHashFunction"  , "SHA256"       , String_, AuthData);
        OPI_Tools.AddField("OAuthAPIVersion"    , Version        , String_, AuthData);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Set OAuth V1 algorithm !NOCLI
// Changes the algorithm for OAuth signatures
//
// Parameters:
// Algorithm    - String - Encryption algorithm: HMAC, RSA           - alg
// HashFunction - String - Hash function for signature: SHA1, SHA256 - hash
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SetOAuthV1Algorithm(Val Algorithm, Val HashFunction) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If AuthType <> "oauth1" Then
            Return Error("SetOAuthV1Algorithm: OAuth v1 authorization must be initialized before the algorithm is changed");
        EndIf;

        OPI_Tools.AddField("OAuthAlgorithm"   , Algorithm   , "String", AuthData);
        OPI_Tools.AddField("OAuthHashFunction", HashFunction, "String", AuthData);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

#EndRegion

#Region RequestProcessing

// Process request !NOCLI
// Creates a request based on the entered data with or without execution
//
// Note:
// `ExecuteRequest=False` can be used to get ready^^
// HTTPConnection and HTTPConnection objects without executing them. See `ReturnRequest` and `ReturnConnection`.
//
// Parameters:
// Method - String  - Request HTTP method                                    - method
// Start  - Boolean - Executes the request immediately after it is generated - run
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function ProcessRequest(Val Method, Val Start = True) Export

    Try

        FormBodyFromCollection();
        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(Method);
        OPI_TypeConversion.GetBoolean(Start);
        RequestMethod = Method;

        AddLog("ProcessRequest: setting advanced call settings");
        If SetAdvancedCallSettings().Error Then Return ЭтотОбъект; EndIf;

        AddLog("ProcessRequest: creation of HTTPRequest object");
        If FormRequest().Error Then Return ЭтотОбъект; EndIf;

        AddLog("ProcessRequest: place the body in the HTTPRequest object");
        If SetRequestBody().Error Then Return ЭтотОбъект; EndIf;

        CompleteHeaders();

        If Start Then
            ExecuteMethod();
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Execute request !NOCLI
// Executes the request if it was created earlier
//
// Parameters:
// Forced - Boolean - Attempted execution without additional checks - force
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function ExecuteRequest(Forced = False) Export

    Try

        If StopExecution() Then Return ЭтотОбъект; EndIf;

        AddLog("ExecuteRequest: executing");

        Return ExecuteMethod(0, 0, Forced);

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Get part !NOCLI
// Sends a request to retrieve data with the Range header
//
// Parameters:
// StartPosition - Number - Position from which to retrieve data  - start
// ByteCount     - Number - Size of the data to retrieve in bytes - bytes
// Method        - String - Request HTTP method                   - method
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function GetPart(Val StartPosition, Val ByteCount, Val Method = "GET") Export

    Try

        FormBodyFromCollection();
        If StopExecution() Then Return ЭтотОбъект; EndIf;

        OPI_TypeConversion.GetLine(Method);
        OPI_TypeConversion.GetNumber(StartPosition);
        OPI_TypeConversion.GetNumber(ByteCount);

        EndPosition = StartPosition + ByteCount - 1;

        SetRange(StartPosition, EndPosition).ProcessRequest(Method, True);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Send data in parts !NOCLI
// Sends the body in multiple requests with the Content-Range header
//
// Parameters:
// ChunkSize - Number - Size of one part for sending - part
// Method    - String - Request HTTP method          - method
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SendDataInParts(Val ChunkSize = 5242880, Val Method = "PUT") Export

    Try

        FormBodyFromCollection();
        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If TypeOf(RequestBody) <> Type("BinaryData") Then
            Raise "Body not set";
        EndIf;

        Repeats   = 0;
        TotalSize = RequestBody.Size();

        RequestReadControl = 0;

        KBytes = 1024;
        MByte  = KBytes * KBytes;

        While RequestReadControl < TotalSize Do

            SendPart(RequestReadControl, ChunkSize, Method);
            Check = CheckPartUpload();

            If Check <> Undefined Then
                Return Check;
            EndIf;

            OPI_Tools.ProgressInformation(RequestReadControl, TotalSize, "MB", MByte);

            RunGarbageCollection();

        EndDo;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Send part !NOCLI
// Sends a request with the specified part of the body and the Content-Range header
//
// Parameters:
// StartPosition - Number - Start position in request body                                - start
// ByteCount     - Number - Number of bytes from the specified start position for sending - bytes
// Method        - String - Request HTTP method                                           - method
//
// Returns:
// DataProcessorObject.OPI_HTTPClient - This processor object
Function SendPart(Val StartPosition, Val ByteCount, Val Method = "PUT") Export

    Try

        FormBodyFromCollection();
        If StopExecution() Then Return ЭтотОбъект; EndIf;

        If TypeOf(RequestBody) <> Type("BinaryData") Then
            Raise "Body not set";
        EndIf;

        OPI_TypeConversion.GetLine(Method);

        RequestReadBodyStream = ?(RequestReadBodyStream = Undefined
            , RequestBody.OpenStreamForRead()
            , RequestReadBodyStream);

        RequestDataReader = ?(RequestDataReader = Undefined
            , New DataReader(RequestReadBodyStream)
            , RequestDataReader);

        If Not RequestReadBodyStream.CurrentPosition() = StartPosition Then
            RequestReadBodyStream.Seek(StartPosition, PositionInStream.Begin);
        EndIf;

        Result = RequestDataReader.Read(ByteCount);

        RequestBodyCurrentSend = Result.GetBinaryData();
        CurrentSize            = RequestBodyCurrentSend.Size();

        If Not ValueIsFilled(RequestBodyCurrentSend) Or CurrentSize = 0 Then
            Return ЭтотОбъект;
        EndIf;

        EndPosition = StartPosition + CurrentSize - 1;

        StreamHeader = StrTemplate("bytes %1-%2/%3"
            , OPI_Tools.NumberToString(StartPosition)
            , OPI_Tools.NumberToString(EndPosition)
            , OPI_Tools.NumberToString(RequestBody.Size()));

        AdditionalHeaders = New Map;
        AdditionalHeaders.Insert("Content-Length", OPI_Tools.NumberToString(CurrentSize));
        AdditionalHeaders.Insert("Content-Range" , StreamHeader);

        SetHeaders(AdditionalHeaders).ProcessRequest(Method, True);

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Return request !NOCLI
// Returns the object of the current HTTP request
//
// Parameters:
// Forced - Boolean - False > The processor object will be returned instead of the request if there were errors in it - force
//
// Returns:
// DataProcessorObject.OPI_HTTPClient, HTTPRequest, Undefined - The request or the same processing object
Function ReturnRequest(Forced = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution() And Not Forced Then Return ЭтотОбъект; EndIf;

    Return Request;

EndFunction

// Return connection !NOCLI
// Returns the object of the current HTTP connection
//
// Parameters:
// Forced - Boolean - False > The processor object will be returned instead of the connection if there were errors in it - force
//
// Returns:
// DataProcessorObject.OPI_HTTPClient, HTTPConnection, Undefined - Connection or the same processor object
Function ReturnConnection(Forced = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution() And Not Forced Then Return ЭтотОбъект; EndIf;

    Return Connection;

EndFunction

#EndRegion

#Region ResponseReceiving

// Return response !NOCLI
// Returns the object of the current HTTP response
//
// Parameters:
// Forced           - Boolean - False > The processor object will be returned instead of the response if there were errors in it - force
// ExceptionOnError - Boolean - Causes an exception with a log if there were errors during processing                            - ex
//
// Returns:
// DataProcessorObject.OPI_HTTPClient, HTTPResponse, Undefined - The response or the same processing object
Function ReturnResponse(Val Forced = False, Val ExceptionOnError = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution(ExceptionOnError) And Not Forced Then Return ЭтотОбъект; EndIf;

    Return Response;

EndFunction

// Return response as JSON object !NOCLI
// Returns the response body as a collection from JSON
//
// Note:
// If it is not possible to obtain a collection from the body, binary data will be returned
//
// Parameters:
// ToMap            - Boolean - Use map instead of structure                                          - map
// ExceptionOnError - Boolean - Causes an exception with a log if there were errors during processing - ex
//
// Returns:
// Arbitrary - The response or the same processing object
Function ReturnResponseAsJSONObject(Val ToMap = True, Val ExceptionOnError = False) Export

    If StopExecution(ExceptionOnError) Then Return ЭтотОбъект; EndIf;

    Try

        OPI_TypeConversion.GetBoolean(ToMap);
        ResponseBody = GetResponseBody();

        Try

            If ResponseBody.Size() > 0 Then
                JSON = OPI_Tools.JsonToStructure(ResponseBody, ToMap);
            Else
                JSON = New Map;
            EndIf;

        Except

            JSON = ResponseBody;

        EndTry;

        ReturnedResponse = ProcessAdvancedResponse(JSON);

        Return ReturnedResponse;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

// Return response as binary data
// Returns the response body as binary data
//
// Parameters:
// Forced           - Boolean - False > The processor object will be returned instead of the response if there were errors in it - force
// ExceptionOnError - Boolean - Causes an exception with a log if there were errors during processing                            - ex
//
// Returns:
// Arbitrary - The response or the same processing object
Function ReturnResponseAsBinaryData(Val Forced = False, Val ExceptionOnError = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution(ExceptionOnError) And Not Forced Then Return ЭтотОбъект; EndIf;

    Try
        BodyBinary = Undefined;
        BodyBinary = GetResponseBody();
    Except

        Error = True;

        If StopExecution(ExceptionOnError) And Not Forced Then
            BodyBinary = ЭтотОбъект;
        EndIf;

    EndTry;

    ReturnedResponse = ProcessAdvancedResponse(BodyBinary);

    Return ReturnedResponse;

EndFunction

// Return response as string !NOCLI
// Returns the body of the response as a string
//
// Parameters:
// Forced           - Boolean - False > The processor object will be returned instead of the response if there were errors in it - force
// ExceptionOnError - Boolean - Causes an exception with a log if there were errors during processing                            - ex
//
// Returns:
// Arbitrary - The response or the same processing object
Function ReturnResponseAsString(Val Forced = False, Val ExceptionOnError = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution(ExceptionOnError) And Not Forced Then Return ЭтотОбъект; EndIf;

    Try
        BodyAsString = Undefined;
        BodyAsString = GetStringFromBinaryData(GetResponseBody());
    Except

        Error = True;

        If StopExecution(ExceptionOnError) And Not Forced Then
            BodyAsString = ЭтотОбъект;
        EndIf;

    EndTry;

    ReturnedResponse = ProcessAdvancedResponse(BodyAsString);

    Return ReturnedResponse;

EndFunction

// Return response filename !NOCLI
// Returns the path to the response body file
//
// Parameters:
// Forced           - Boolean - False > The processor object will be returned instead of the response if there were errors in it - force
// ExceptionOnError - Boolean - Causes an exception with a log if there were errors during processing                            - ex
//
// Returns:
// Arbitrary - The response or the same processing object
Function ReturnResponseFilename(Val Forced = False, Val ExceptionOnError = False) Export

    OPI_TypeConversion.GetBoolean(Forced);

    If StopExecution(ExceptionOnError) And Not Forced Then Return ЭтотОбъект; EndIf;

    Try
        BodyFileName = Undefined;
        BodyFileName = Response.GetBodyFileName();
    Except

        Error = True;

        If StopExecution(ExceptionOnError) And Not Forced Then
            BodyFileName = ЭтотОбъект;
        EndIf;

    EndTry;

    ReturnedResponse = ProcessAdvancedResponse(BodyFileName);

    Return ReturnedResponse;

EndFunction

#EndRegion

#EndRegion

#Region Private

#Region HTTP

Function ConvertParameterToString(Val Value)

    EncodeURL = GetSetting("URLencoding");

    If TypeOf(Value) = Type("Array") Then

        Value = OPI_Tools.CopyCollection(Value);

        For N        = 0 To Value.UBound() Do
            Value[N] = ConvertParameterToString(Value[N]);
        EndDo;

        Value = StrConcat(Value, ",");

        If EncodeURL Then
            Value = OPI_Tools.GetEncodedString(Value, "URLInURLEncoding");
        EndIf;

        Value = "[" + Value + "]";

    ElsIf TypeOf(Value) = Type("Map") Or TypeOf(Value) = Type("Structure") Then

        Value          = OPI_Tools.CopyCollection(Value);
        JSONParameters = New JSONWriterSettings(JSONLineBreak.None, "");

        JSONWriter = New JSONWriter;
        JSONWriter.SetString(JSONParameters);

        WriteJSON(JSONWriter, Value);
        Value = JSONWriter.Close();

    ElsIf TypeOf(Value) = Type("Boolean") Then

        Value = ?(Value, "true", "false");

    Else

        OPI_TypeConversion.GetLine(Value);

        If EncodeURL Then
            Value = OPI_Tools.GetEncodedString(Value, "URLencoding");
        EndIf;

    EndIf;

    Return Value;

EndFunction

Function SetBodyFromBinaryData(Val Value)

    OPI_TypeConversion.GetBinaryData(Value, True, False);

    RequestBody           = Value;
    RequestBodyStream     = Undefined;
    RequestReadBodyStream = Undefined;
    RequestDataReader     = Undefined;
    RequestDataWriter     = Undefined;

    Return ЭтотОбъект;

EndFunction

Function SetBodyFromString(Val Value, Val WriteBOM = False)

    If TypeOf(Value) = Type("BinaryData") Then

        RequestBody           = Value;
        RequestBodyStream     = Undefined;
        RequestReadBodyStream = Undefined;
        RequestDataReader     = Undefined;
        RequestDataWriter     = Undefined;

    Else

        Encoding = GetSetting("EncodeRequestBody");

        OPI_TypeConversion.GetLine(Value);
        OPI_TypeConversion.GetBoolean(WriteBOM);

        RequestBody           = GetBinaryDataFromString(Value, Encoding, WriteBOM);
        RequestBodyStream     = Undefined;
        RequestReadBodyStream = Undefined;
        RequestDataReader     = Undefined;
        RequestDataWriter     = Undefined;

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function SplitURL()

    AddLog("SplitURL: splitting a request into component parts");

    URL = RequestURL;

    RequestProtected = Not StrStartsWith(RequestURL, "http://");

    AddLog("SplitURL: Secure = " + String(RequestProtected));

    URL = StrReplace(URL, "https://", "");
    URL = StrReplace(URL, "http://" , "");

    Section = StrFind(URL, "#");

    If Section > 0 Then

        RequestSection = Right(URL, StrLen(URL) - Section + 1);
        AddLog("SplitURL: Section = " + RequestSection);

        URL = Left(URL, Section - 1);

    EndIf;

    If StrFind(URL, "/") = 0 Then
        RequestAdress    = "";
        RequestDomain    = URL;
    Else
        RequestAdress    = Right(URL, StrLen(URL) - StrFind(URL, "/", SearchDirection.FromBegin) + 1);
        RequestDomain    = Left(URL, StrFind(URL, "/", SearchDirection.FromBegin) - 1);
    EndIf;

    AddLog("SplitURL: Address = " + RequestAdress);
    AddLog("SplitURL: Domain = " + RequestDomain);

    If StrFind(RequestDomain, ":") <> 0 Then

        HostPort      = StrSplit(RequestDomain, ":");
        RequestDomain = HostPort[0];
        RequestPort   = HostPort[1];

        OPI_TypeConversion.GetNumber(RequestPort);

    Else

        RequestPort = ?(RequestProtected, 443, 80);

    EndIf;

    AddLog("SplitURL: Port = " + OPI_Tools.NumberToString(RequestPort));

    If OPI_Tools.IsOneScript() And RequestProtected Then
        RequestServer = "https://" + RequestDomain;
    Else
        RequestServer = RequestDomain;
    EndIf;

    AddLog("SplitURL: Host = " + RequestServer);

    Return ЭтотОбъект;

EndFunction

Function GetRedirectURL(Val URL)

    If StrStartsWith(URL, "http://") Or StrStartsWith(URL, "https://") Then
        Return URL;
    EndIf;

    Protocol = ?(RequestProtected, "https://", "http://");

    If StrStartsWith(URL, "//") Then
        Return Protocol + URL;
    EndIf;

    DefaultPort = ?(RequestProtected, 443, 80);
    Port        = ?(RequestPort = DefaultPort, "", ":" + OPI_Tools.NumberToString(RequestPort));
    URLBase     = Protocol + RequestDomain + Port;

    If StrStartsWith(URL, "/") Then
        Return URLBase + URL;
    EndIf;

    If StrStartsWith(URL, "#") Then
        Return URLBase + RequestAdress + URL;
    EndIf;

    BaseAddress        = RequestAdress;
    ParametersPosition = StrFind(BaseAddress, "?");

    If ParametersPosition > 0 Then
        BaseAddress = Left(BaseAddress, ParametersPosition - 1);
    EndIf;

    If StrStartsWith(URL, "?") Then
        Return URLBase + BaseAddress + URL;
    EndIf;

    SlashPosition = StrFind(BaseAddress, "/", SearchDirection.FromEnd);
    BaseDirectory = ?(SlashPosition > 0, Left(BaseAddress, SlashPosition), "/");

    Return URLBase + BaseDirectory + URL;

EndFunction

Function FormRequest()

    If Not ValueIsFilled(RequestURL) Then
        Return Error("URL is not set");
    EndIf;

    AddLog("FormRequest: Adding parameters");
    CompleteURLWithParameters();

    AddLog("FormRequest: Creating a request object");
    CreateRequest();

    AddLog("FormRequest: Creating a connection object");
    CreateConnection();

    Return ЭтотОбъект;

EndFunction

Function SetAdvancedCallSettings()

    CallSettings = OPI_AdvancedCall.GetCurrentSettings();

    If Not ValueIsFilled(CallSettings) Then
        AddLog("SetAdvancedCallSettings: Settings not found");
        Return ЭтотОбъект;
    EndIf;

    Try

        ProxySettings            = OPI_Tools.GetOr(CallSettings, "proxy" , Undefined);
        TimeoutSettings          = OPI_Tools.GetOr(CallSettings, "timeout" , Undefined);
        AdvancedResponseSettings = OPI_Tools.GetOr(CallSettings, "adv_response", Undefined);
        AttemptSetting           = OPI_Tools.GetOr(CallSettings, "retries" , Undefined);

        If ProxySettings <> Undefined Then

            If TypeOf(ProxySettings) = Type("InternetProxy") Then
                RequestProxy         = ProxySettings;
            Else

                ErrorText = "Advanced call: incorrect proxy settings passed (neither InternetProxy nor a collection)";
                OPI_TypeConversion.GetKeyValueCollection(ProxySettings, ErrorText);

                Protocol_         = OPI_Tools.GetOr(ProxySettings, "Protocol" , Undefined);
                Host_             = OPI_Tools.GetOr(ProxySettings, "Host" , Undefined);
                Port_             = OPI_Tools.GetOr(ProxySettings, "Port" , Undefined);
                User_             = OPI_Tools.GetOr(ProxySettings, "User" , Undefined);
                Password_         = OPI_Tools.GetOr(ProxySettings, "Password" , Undefined);
                OSAuthentication_ = OPI_Tools.GetOr(ProxySettings, "UseOSAuthentication", Undefined);

                RequestProxy = New InternetProxy();
                RequestProxy.Set(Protocol_, Host_, Port_, User_, Password_, OSAuthentication_);

            EndIf;

        EndIf;

        If TimeoutSettings <> Undefined Then
            OPI_TypeConversion.GetNumber(TimeoutSettings);
            RequestTimeout = TimeoutSettings;
        EndIf;

        If AdvancedResponseSettings <> Undefined Then
            OPI_TypeConversion.GetBoolean(AdvancedResponseSettings);
            AdvancedResponse = AdvancedResponseSettings;
        EndIf;

        If AttemptSetting <> Undefined Then
            OPI_TypeConversion.GetNumber(AttemptSetting);
            MaxAttempts(AttemptSetting);
        EndIf;

        Return ЭтотОбъект;

    Except
        Return Error(DetailErrorDescription(ErrorInfo()));
    EndTry;

EndFunction

Function CreateRequest()

    Headers = GetDefaultHeaders();
    Request = New HTTPRequest(RequestAdressFull, Headers);

    Return ЭтотОбъект;

EndFunction

Function CreateConnection()

    If Not ValueIsFilled(RequestPort) Then
        RequestPort = ?(RequestProtected, 443, 80);
    EndIf;

    If RequestProtected Then

        If OPI_Tools.IsOneScript() Then

            Connection = New HTTPConnection(RequestServer
                , RequestPort
                , RequestUser
                , RequestPassword
                , RequestProxy
                , RequestTimeout);

        Else

            SSL        = New OpenSSLSecureConnection;
            Connection = New HTTPConnection(RequestServer
            , RequestPort
            , RequestUser
            , RequestPassword
            , RequestProxy
            , RequestTimeout
            , SSL);

        EndIf;

    Else

        Connection = New HTTPConnection(RequestServer
            , RequestPort
            , RequestUser
            , RequestPassword
            , RequestProxy
            , RequestTimeout);

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function CompleteURLWithParameters()

    If StrEndsWith(RequestAdress, "?") Or Not ValueIsFilled(RequestURLParams) Then
        FirstSymbol = "";
    ElsIf StrFind(RequestAdress, "?") <> 0 Then
        FirstSymbol = "&";
    Else
        FirstSymbol = "?";
    EndIf;

    RequestUri        = RequestAdress + FirstSymbol + RequestParametersToString(RequestURLParams);
    RequestAdressFull = RequestUri + RequestSection;

    Return ЭтотОбъект;

EndFunction

Function RequestParametersToString(Val Parameters)

    If Not ValueIsFilled(Parameters) Then
        Return "";
    EndIf;

    AddLog("RequestParametersToString: Retrieve collection KeyValue");
    OPI_TypeConversion.GetKeyValueCollection(Parameters);

    ParameterString = "";

    AddLog("RequestParametersToString: Adding parameters");
    For Each Parameter In Parameters Do

        CurrentValue = Parameter.Value;
        CurrentKey   = Parameter.Key;

        If Not TypeOf(CurrentValue) = Type("Array") Or Not GetSetting("SplitArrayParams") Then

            ParameterValue = ConvertParameterToString(CurrentValue);
            ParameterString = ParameterString + Parameter.Key + "=" + ParameterValue + "&";

        Else

            ParameterValue  = SplitArrayAsURLParameters(CurrentKey, CurrentValue);
            ParameterString = ParameterString + ParameterValue + "&";

        EndIf;

    EndDo;

    ParameterString = Left(ParameterString, StrLen(ParameterString) - 1);

    Return ParameterString;

EndFunction

Function SplitArrayAsURLParameters(Val Key, Val Value)

    KeyArray = StrTemplate("%1%2=", Key, ?(GetSetting("ArraysSquareBrackets"), "[]", ""));
    Value = OPI_Tools.CopyCollection(Value);

    For N = 0 To Value.UBound() Do

        CurrentValue = Value[N];

        OPI_TypeConversion.GetLine(CurrentValue);

        If GetSetting("URLencoding") Then
            CurrentValue = OPI_Tools.GetEncodedString(CurrentValue, "URLInURLEncoding");
        EndIf;

        Value.Set(N, KeyArray + CurrentValue);

    EndDo;

    ParameterString = StrConcat(Value, "&");

    Return ParameterString;

EndFunction

Function GetDefaultHeaders()

    Headers = New Map;

    Headers.Insert("Accept"         , "*/*");
    Headers.Insert("Connection"     , "keep-alive");
    Headers.Insert("Accept-Charset" , "utf-8");

    Return Headers;

EndFunction

Function CompleteHeaders()

    If Request.Headers.Get("Content-Length") = Undefined Then

        AddLog("CompleteHeaders: Content-Length setting");

        If RequestBodyFile = Undefined Then

            If RequestBody = Undefined Then
                BodySize   = 0;
            Else
                BodySize   = RequestBody.Size();
            EndIf;

        Else

            BodyFile = New File(RequestBodyFile);
            BodySize = BodyFile.Size();

        EndIf;

        OPI_TypeConversion.GetLine(BodySize);
        Request.Headers.Insert("Content-Length" , BodySize);

    EndIf;

    CompleteAuthHeaders();

    If GetSetting("gzip") Then
        AddLog("CompleteHeaders: setting the gzip header");
        Request.Headers.Insert("Accept-Encoding", "gzip");
    EndIf;

    If ValueIsFilled(RequestDataType) Then
        Request.Headers.Insert("Content-Type", RequestDataType);
    EndIf;

    If TypeOf(RequestHeaders) = Type("Map") Then

        For Each RequestHeader In RequestHeaders Do
            Request.Headers.Insert(RequestHeader.Key, RequestHeader.Value);
        EndDo;

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function CompleteAuthHeaders()

    If Not ValueIsFilled(AuthType) Then
        Return ЭтотОбъект;
    EndIf;

    If AuthType = "aws4" Then

        AddLog("CompleteAuthHeaders: generating AWS4 Authorization header");
        AddAWS4();

    ElsIf AuthType = "oauth1" Then

        AddLog("CompleteAuthHeaders: generating OAuth V1 Authorization header");
        AddOAuthV1Header();

    Else

        AddLog("CompleteAuthHeaders: generating Bearer Authorization header");
        Request.Headers.Insert("Authorization", StrTemplate("Bearer %1", AuthData));

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function SetRequestBody()

    If Multipart Then
        EndMultipartBody();
    EndIf;

    If ValueIsFilled(RequestBodyFile) Then
        Request.SetBodyFileName(RequestBodyFile);
    Else

        RequestBodyCurrent = ?(RequestBodyCurrentSend = Undefined, RequestBody, RequestBodyCurrentSend);

        If TypeOf(RequestBody) = Type("BinaryData") Then
            Request.SetBodyFromBinaryData(RequestBodyCurrent);
        EndIf;

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function ExecuteMethod(Val RedirectCount = 0, Val ErrorCount = 0, Val Forced = False)

    OPI_TypeConversion.GetBoolean(Forced);

    If (Request = Undefined Or Connection = Undefined) And Not Forced Then
        Return Error("ExecuteMethod: the request was not generated before execution");
    EndIf;

    Try

        If ValueIsFilled(RequestOutputFile) Then

            LogText = StrTemplate("ExecuteMethod: sending request with response written to file %1", RequestOutputFile);
            AddLog(LogText);

            Response = Connection.CallHTTPMethod(RequestMethod, Request, RequestOutputFile);

        Else

            AddLog("ExecuteMethod: sending request");
            Response = Connection.CallHTTPMethod(RequestMethod, Request);

        EndIf;

        LogText = StrTemplate("ExecuteMethod: response received, code %1", Response.StatusCode);
        AddLog(LogText);

    Except

        LogText = StrTemplate("ExecuteMethod: internal error - %1", ErrorDescription());
        AddLog(LogText);

        Response = Undefined;

    EndTry;

    NeedsResend = CheckResendNecessity(RedirectCount, ErrorCount);

    If NeedsResend Then

        If OPI_Tools.IsOneScript() Then
            ProcessRequest(RequestMethod, False);
        EndIf;

        ExecuteMethod(RedirectCount, ErrorCount, Forced);

    Else

        If Response = Undefined Then

            ResponseStatusCode = 0;
            Error              = True;
            ResponseHeaders    = New Map;

        Else

            ResponseStatusCode = Response.StatusCode;
            ResponseHeaders    = Response.Headers;

        EndIf;

    EndIf;

    Return ЭтотОбъект;

EndFunction

Function CheckResendNecessity(RedirectCount, ErrorCount)

    If ThisIsRedirection() Then

        MaximumNumberOfRedirects = GetSetting("MaxRedirects");

        If RedirectCount < MaximumNumberOfRedirects Then

            URL = Response.Headers["Location"];

            If ValueIsFilled(URL) Then

                RedirectCount = RedirectCount + 1;

                LogText = StrTemplate("ExecuteMethod: redirection %1/%2, moving to %3"
                    , RedirectCount
                    , MaximumNumberOfRedirects
                    , URL);

                AddLog(LogText);
                SetURL(GetRedirectURL(URL));
                CreateConnection();

                Request.ResourceAddress = RequestAdress;

                Return True;

            Else

                LogText = "ExecuteMethod: redirection, Location missing, termination";
                AddLog(LogText);
                Return False;

            EndIf;

        Else
            AddLog("ExecuteMethod: maximum number of redirections reached, termination");
            Return False;
        EndIf;

    EndIf;

    ThisIsServerError = ThisIsServerError();
    IsInternalError   = IsInternalError();

    If ThisIsServerError Or IsInternalError Then

        If ThisIsServerError Then
            RepeatTemplate = "ExecuteMethod: server error, retry attempt %1/%2";
        Else
            RepeatTemplate = "ExecuteMethod: client internal error, retrying %1/%2";
        EndIf;

        CompletionTemplate = "ExecuteMethod: maximum number of errors reached, terminating";
        MaximumRetryCount  = GetSetting("MaxAttempts");

        If ErrorCount < MaximumRetryCount Then

            ErrorCount = ErrorCount + 1;

            LogText = StrTemplate(RepeatTemplate
                , ErrorCount
                , MaximumRetryCount);

            AddLog(LogText);

            Return True;

        Else
            AddLog(CompletionTemplate);
            Return False;
        EndIf;

    EndIf;

    If IsAuthorizationError() And AuthType = "digest" And Not AuthDigestRepeat Then

        If ProcessDigest() Then
            AuthDigestRepeat = True;
            Return True;
        EndIf;

    EndIf;

    Return False;

EndFunction

Function GetResponseBody()

    NeedsUnpacking = False;

    For Each ResponseHeader In Response.Headers Do

        HeaderKey   = ResponseHeader.Key;
        HeaderValue = ResponseHeader.Value;

        If Lower(HeaderKey)       = "content-encoding" Then
            If Lower(HeaderValue) = "gzip" Then
                NeedsUnpacking    = True;
                Break;
            EndIf;
        EndIf;

    EndDo;

    If NeedsUnpacking Then
        Data = UnpackResponse(Response);
    Else
        Data = GetResponseBodyAsBinaryData();
    EndIf;

    Data = ?(TypeOf(Data) = Type("HTTPResponse"), GetResponseBodyAsBinaryData(), Data);

    If Not TypeOf(Data) = Type("BinaryData") Then
        OPI_TypeConversion.GetBinaryData(Data);
    EndIf;

    Return Data;

EndFunction

Function ThisIsRedirection()

    If Response = Undefined Then
        Return False;
    EndIf;

    Redirection  = 300;
    RequestError = 400;

    ThisIsRedirection = Response.StatusCode >= Redirection
        And Response.StatusCode < RequestError
        And ValueIsFilled(Response.Headers["Location"]);

    Return ThisIsRedirection;

EndFunction

Function ThisIsServerError()

    If Response = Undefined Then
        Return False;
    EndIf;

    ServerError = 500;

    ThisIsServerError = Response.StatusCode >= ServerError;

    Return ThisIsServerError;

EndFunction

Function IsInternalError()

    IsInternalError = Response = Undefined;

    Return IsInternalError;

EndFunction

Function IsAuthorizationError()

    If Response = Undefined Then
        Return False;
    EndIf;

    AuthorizationError = 401;

    IsAuthorizationError = Response.StatusCode = AuthorizationError;

    Return IsAuthorizationError;

EndFunction

Function GetResponseBodyAsBinaryData()

    BodyStream = Response.GetBodyAsStream();

    If BodyStream = Undefined Then
        Return GetBinaryDataFromString("");
    EndIf;

    DataReader    = New DataReader(BodyStream);
    ReadingResult = DataReader.Read();
    Data          = ReadingResult.GetBinaryData();

    DataReader.Close();
    BodyStream.Close();

    Return Data;

EndFunction

Function GetResponseBodyAsBinaryOrPath()

    BodyFileName = Response.GetBodyFileName();

    If Not ValueIsFilled(BodyFileName) Then
        Return GetResponseBodyAsBinaryData();
    Else
        Return BodyFileName;
    EndIf;

EndFunction

Function GetRequestBodyAsBinaryData()

    If ValueIsFilled(RequestBodyFile) Then
        Data = New BinaryData(RequestBodyFile);
    Else
        Data = RequestBody;
    EndIf;

    If Data  = Undefined Then
        Data = GetBinaryDataFromString("");
    EndIf;

    Return Data;

EndFunction

Function CheckPartUpload()

    SuccessCode      = 200;
    RequestErrorCode = 400;
    ServerErrorCode  = 500;

    If ResponseStatusCode >= SuccessCode And ResponseStatusCode < RequestErrorCode Then

        UploadedData = ResponseHeaders.Get("Range");

        If ValueIsFilled(UploadedData) Then

            UploadedData = StrReplace(UploadedData, "bytes=", "");
            ArrayOfInformation = StrSplit(UploadedData, "-", False);
            PartsRequired      = 2;

            If ArrayOfInformation.Count() = PartsRequired Then
                RequestReadControl        = Number(ArrayOfInformation[1]) + 1;
            Else
                RequestReadControl        = RequestReadControl + RequestBodyCurrentSend.Size();
            EndIf;

        Else

            RequestReadControl = RequestReadControl + RequestBodyCurrentSend.Size();

        EndIf;

    ElsIf ResponseStatusCode >= ServerErrorCode Then

        If Repeats < 3 Then
            Repeats = Repeats + 1;
        Else
            Return ЭтотОбъект;
        EndIf;

    Else
        Return ЭтотОбъект;
    EndIf;

    Return Undefined;

EndFunction

Function SetRange(Val StartPosition, Val EndPosition)

    StreamHeader = StrTemplate("bytes=%1-%2"
        , OPI_Tools.NumberToString(StartPosition)
        , OPI_Tools.NumberToString(EndPosition));

    AdditionalHeaders = New Map;
    AdditionalHeaders.Insert("Range"          , StreamHeader);
    AdditionalHeaders.Insert("Accept-Encoding", "identity");

    Return SetHeaders(AdditionalHeaders);

EndFunction

Procedure CancelMultipartBody()

    If Not Multipart Then
        Return;
    EndIf;

    AddLog("CancelMultipartBody: Deleting recorded data");
    Multipart = False;

    Try
        RequestDataWriter.Close();
    Except
        AddLog("CancelMultipartBody: Could not close the writer. It may have already been closed");
    EndTry;

    If ValueIsFilled(RequestBodyFile) Then

        Try

            DeleteFiles(RequestBodyFile);
            AddLog("CancelMultipartBody: The body file has been deleted");

        Except
            AddLog("CancelMultipartBody: Failed to delete the body file. It may have already been deleted");
        EndTry;

    Else

        If TypeOf(RequestBodyStream) = Type("MemoryStream") Then

            Try
                RequestBodyStream.Close();
            Except
                AddLog("CancelMultipartBody: Failed to close the stream. It may have already been closed");
            EndTry;

        EndIf;

    EndIf;

    RequestDataWriter = Undefined;
    RequestBodyFile   = Undefined;

EndProcedure

Procedure WriteBinaryData(DataWriter, Val BinaryData)

    ChunkSize       = 268435456;
    BytesRead       = 0;
    CurrentPosition = 0;
    TotalSize       = BinaryData.Size();

    While BytesRead < TotalSize Do

        DataReader  = New DataReader(BinaryData);
        BytesRead   = DataReader.Skip(CurrentPosition);
        Result      = DataReader.Read(ChunkSize);
        CurrentData = Result.GetBinaryData();
        CurrentSize = CurrentData.Size();

        If Not ValueIsFilled(CurrentData) Then
            Break;
        EndIf;

        DataWriter.Write(CurrentData);

        FreeObject(CurrentData);
        RunGarbageCollection();

        CurrentPosition = CurrentPosition + CurrentSize;

    EndDo;

EndProcedure

Procedure EndMultipartBody()

    Try
        RequestDataWriter.WriteLine("--" + Boundary + "--" + LineSeparator);
        RequestDataWriter.Close();
    Except
        AddLog("EndMultipartBody: Could not close the writer. It may have already been closed");
    EndTry;

    If TypeOf(RequestBodyStream) = Type("MemoryStream") Then
        RequestBody              = RequestBodyStream.CloseAndGetBinaryData();
    EndIf;

EndProcedure

#EndRegion

#Region GZip

// Structure description at https://pkware.cachefly.net/webdocs/casestudies/APPNOTE.TXT
// Source: https://github.com/vbondarevsky/Connector

// Connector: convenient HTTP client for 1C:Enterprise 8
//
// Copyright 2017-2023 Vladimir Bondarevskiy
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//
//
// URL: https://github.com/vbondarevsky/Connector
// e-mail: vbondarevsky@gmail.com
// Version: 2.4.8
//
// Requirements: 1C platform version 8.3.10 and above

// BSLLS:MagicNumber-off

Function UnpackResponse(Response)

    Try
        Return ReadGZip(GetResponseBodyAsBinaryOrPath());
    Except
        Return Response;
    EndTry;

EndFunction

Function ReadGZip(CompressedData)

    GZipPrefixSize  = 10;
    GZipPostfixSize = 8;

    SizeDD  = ZipSizeDD();
    SizeCDH = ZipSizeCDH();
    SizeESD = ZipSizeEOCD();
    SizeLFH = ZipSizeLFH();

    DataReader = New DataReader(CompressedData);
    DataReader.Skip(GZipPrefixSize);

    CompressedDataSize = DataReader.SourceStream().Size() - GZipPrefixSize - GZipPostfixSize;

    ZipStream = New MemoryStream(SizeLFH + CompressedDataSize + SizeDD + SizeCDH + SizeESD);

    DataWriter = New DataWriter(ZipStream);
    DataWriter.WriteBinaryDataBuffer(ZipLFH());
    DataReader.CopyTo(DataWriter, CompressedDataSize);

    DataWriter.Close();
    DataWriter = New DataWriter(ZipStream);

    CRC32                = DataReader.ReadInt32();
    UncompressedDataSize = DataReader.ReadInt32();
    DataReader.Close();

    DataWriter.WriteBinaryDataBuffer(ZipDD(CRC32 , CompressedDataSize, UncompressedDataSize));
    DataWriter.WriteBinaryDataBuffer(ZipCDH(CRC32, CompressedDataSize, UncompressedDataSize));
    DataWriter.WriteBinaryDataBuffer(ZipEOCD(CompressedDataSize));
    DataWriter.Close();

    Return ReadZip(ZipStream);

EndFunction

Function ReadZip(CompressedData, ErrorText = Undefined)

    Directory     = GetTempFileName();
    ReadingZip    = New ZipFileReader(CompressedData);
    FileName      = ReadingZip.Items[0].Name;
    Try
        ReadingZip.Extract(ReadingZip.Items[0], Directory, ZIPRestoreFilePathsMode.DontRestore);
    Except
        // Ignore archive integrity check, just read the result
        ErrorText = DetailErrorDescription(ErrorInfo());
    EndTry;
    ReadingZip.Close();

    Result = New BinaryData(Directory + GetPathSeparator() + FileName);

    DeleteFiles(Directory);

    Return Result;

EndFunction

Function ZipSizeLFH()

    Return 34;

EndFunction

Function ZipSizeDD()

    Return 16;

EndFunction

Function ZipSizeCDH()

    Return 50;

EndFunction

Function ZipSizeEOCD()

    Return 22;

EndFunction

Function ZipLFH()

    // Local file header
    Buffer = New BinaryDataBuffer(ZipSizeLFH());
    Buffer.WriteInt32(0, 67324752); // signature 0x04034b50
    Buffer.WriteInt16(4, 20); // version
    Buffer.WriteInt16(6, 10); // bit flags
    Buffer.WriteInt16(8, 8); // compression method
    Buffer.WriteInt16(10, 0); // time
    Buffer.WriteInt16(12, 0); // date
    Buffer.WriteInt32(14, 0); // crc-32
    Buffer.WriteInt32(18, 0); // compressed size
    Buffer.WriteInt32(22, 0); // uncompressed size
    Buffer.WriteInt16(26, 4); // filename length - "data"
    Buffer.WriteInt16(28, 0); // extra field length
    Buffer.Write(30, GetBinaryDataBufferFromString("data", "ascii", False));

    Return Buffer;

EndFunction

Function ZipDD(CRC32, CompressedDataSize, UncompressedDataSize)

    // Data descriptor
    Buffer = New BinaryDataBuffer(ZipSizeDD());
    Buffer.WriteInt32(0, 134695760);
    Buffer.WriteInt32(4, CRC32);
    Buffer.WriteInt32(8, CompressedDataSize);
    Buffer.WriteInt32(12, UncompressedDataSize);

    Return Buffer;

EndFunction

Function ZipCDH(CRC32, CompressedDataSize, UncompressedDataSize)

    // Central directory header
    Buffer = New BinaryDataBuffer(ZipSizeCDH());
    Buffer.WriteInt32(0, 33639248); // signature 0x02014b50
    Buffer.WriteInt16(4, 798); // version made by
    Buffer.WriteInt16(6, 20); // version needed to extract
    Buffer.WriteInt16(8, 10); // bit flags
    Buffer.WriteInt16(10, 8); // compression method
    Buffer.WriteInt16(12, 0); // time
    Buffer.WriteInt16(14, 0); // date
    Buffer.WriteInt32(16, CRC32); // crc-32
    Buffer.WriteInt32(20, CompressedDataSize); // compressed size
    Buffer.WriteInt32(24, UncompressedDataSize); // uncompressed size
    Buffer.WriteInt16(28, 4); // file name length
    Buffer.WriteInt16(30, 0); // extra field length
    Buffer.WriteInt16(32, 0); // file comment length
    Buffer.WriteInt16(34, 0); // disk number start
    Buffer.WriteInt16(36, 0); // internal file attributes
    Buffer.WriteInt32(38, 2176057344); // external file attributes
    Buffer.WriteInt32(42, 0); // relative offset of local header
    Buffer.Write(46, GetBinaryDataBufferFromString("data", "ascii", False));

    Return Buffer;

EndFunction

Function ZipEOCD(CompressedDataSize)

    // End of central directory
    SizeCDH = 50;
    Buffer = New BinaryDataBuffer(ZipSizeEOCD());
    Buffer.WriteInt32(0, 101010256); // signature 0x06054b50
    Buffer.WriteInt16(4, 0); // number of this disk
    Buffer.WriteInt16(6, 0); // number of the disk with the start of the central directory
    Buffer.WriteInt16(8, 1); // total number of entries in the central directory on this disk
    Buffer.WriteInt16(10, 1); // total number of entries in the central directory
    Buffer.WriteInt32(12, SizeCDH); // size of the central directory
    // offset of start of central directory with respect to the starting disk number
    Buffer.WriteInt32(16, ZipSizeLFH() + CompressedDataSize + ZipSizeDD());
    Buffer.WriteInt16(20, 0); // the starting disk number

    Return Buffer;

EndFunction

// BSLLS:MagicNumber-on

#EndRegion

#Region AWS4

Function AddAWS4()

    AuthorizationHeader = CreateAuthorizationHeader();

    Request.Headers.Insert("Authorization", AuthorizationHeader);

    Return ЭтотОбъект;

EndFunction

Function CreateAuthorizationHeader()

    AccessKey   = AuthData["AccessKey"];
    CurrentDate = OPI_Tools.GetCurrentUniversalDate();
    Host        = Connection.Host;

    If Connection.Port <> 80 And Connection.Port <> 443 Then
        Host = StrTemplate("%1:%2", Host, OPI_Tools.NumberToString(Connection.Port));
    EndIf;

    Request.Headers.Insert("x-amz-date", OPI_Tools.ISOTimestamp(CurrentDate));
    Request.Headers.Insert("Host"      , Host);

    MainParts = GetMainSignatureParts(CurrentDate);

    Scope       = MainParts["Scope"];
    Signature   = MainParts["Signature"];
    HeadersKeys = MainParts["HeadersKeys"];

    AuthorizationHeader = FormAuthorizationHeader(AccessKey, Scope, Signature, HeadersKeys);

    Return AuthorizationHeader;

EndFunction

Function GetMainSignatureParts(Val CurrentDate)

    SecretKey = AuthData["SecretKey"];
    Region    = AuthData["Region"];
    Service   = AuthData["Service"];

    SignKey          = GetSignatureKey(SecretKey, Region, Service, CurrentDate);
    CanonicalRequest = CreateCanonicalRequest();
    Scope            = CreateScope(Region, Service, CurrentDate);
    StringToSign     = CreateSignatureString(CanonicalRequest, Scope, CurrentDate);

    Signature = OPI_Cryptography.HMAC(SignKey, StringToSign, "SHA256");
    Signature = Lower(GetHexStringFromBinaryData(Signature));

    HeadersKeys = GetHeadersKeysString();

    PartsStructure = New Structure;

    PartsStructure.Insert("Scope"      , Scope);
    PartsStructure.Insert("Signature"  , Signature);
    PartsStructure.Insert("HeadersKeys", HeadersKeys);

    Return PartsStructure;

EndFunction

Function FormAuthorizationHeader(Val AccessKey, Val Scope, Val Signature, Val HeadersKeys)

    HeaderTemplate = "AWS4-HMAC-SHA256 "
        + "Credential=%1/%2, "
        + "SignedHeaders=%3, "
        + "Signature=%4";

    AuthorizationHeader = StrTemplate(HeaderTemplate, AccessKey, Scope, HeadersKeys, Signature);

    Return AuthorizationHeader;

EndFunction

Function GetSignatureKey(Val SecretKey, Val Region, Val Service, Val CurrentDate)

    SecretKey  = GetBinaryDataFromString("AWS4" + SecretKey);
    DateData = GetBinaryDataFromString(Format(CurrentDate, "DF=yyyyMMdd;"));
    Region     = GetBinaryDataFromString(Region);
    Service    = GetBinaryDataFromString(Service);
    AWSRequest = GetBinaryDataFromString("aws4_request");
    SHA256_    = "SHA256";

    DataKey    = OPI_Cryptography.HMAC(SecretKey, DateData, SHA256_);
    RegionKey  = OPI_Cryptography.HMAC(DataKey, Region, SHA256_);
    ServiceKey = OPI_Cryptography.HMAC(RegionKey, Service, SHA256_);

    FinalKey = OPI_Cryptography.HMAC(ServiceKey, AWSRequest, SHA256_);

    Return FinalKey;

EndFunction

Function CreateCanonicalRequest()

    RequestTemplate = "";
    RequestBody     = GetRequestBodyAsBinaryData();
    HashSum         = OPI_Cryptography.Hash(RequestBody, "SHA256");
    PartsAmount     = 6;

    Request.Headers.Insert("x-amz-content-sha256", Lower(GetHexStringFromBinaryData(HashSum)));

    For N = 1 To PartsAmount Do

        RequestTemplate = RequestTemplate + "%" + String(N) + ?(N = PartsAmount, "", Chars.LF);

    EndDo;

    Method          = Upper(RequestMethod);
    URIString       = GetURIString();
    ParameterString = GetParamsString();
    HeadersString   = GetHeadersString();
    KeysString      = GetHeadersKeysString();

    HashString = Lower(GetHexStringFromBinaryData(HashSum));

    CanonicalRequest = StrTemplate(RequestTemplate
        , Method
        , URIString
        , ParameterString
        , HeadersString
        , KeysString
        , HashString);

    Return CanonicalRequest;

EndFunction

Function CreateScope(Val Region, Val Service, Val CurrentDate)

    CommonDate = Format(CurrentDate, "DF=yyyyMMdd;");

    Scope = New Array;
    Scope.Add(CommonDate);
    Scope.Add(Region);
    Scope.Add(Service);
    Scope.Add("aws4_request");

    ScopeString = StrConcat(Scope, "/");

    Return ScopeString;

EndFunction

Function CreateSignatureString(Val CanonicalRequest, Val Scope, Val CurrentDate)

    StringTemplate = "";
    Algorithm      = "AWS4-HMAC-SHA256";
    DateISO        = OPI_Tools.ISOTimestamp(CurrentDate);
    PartsAmount    = 4;

    CanonicalRequest = GetBinaryDataFromString(CanonicalRequest);
    CanonicalRequest = OPI_Cryptography.Hash(CanonicalRequest, "SHA256");
    CanonicalRequest = Lower(GetHexStringFromBinaryData(CanonicalRequest));

    For N = 1 To PartsAmount Do

        StringTemplate = StringTemplate + "%" + String(N) + ?(N = PartsAmount, "", Chars.LF);

    EndDo;

    SignatureString = StrTemplate(StringTemplate, Algorithm, DateISO, Scope, CanonicalRequest);
    SignatureString = GetBinaryDataFromString(SignatureString);

    Return SignatureString;

EndFunction

Function GetHeadersKeysString()

    HeadersList = New ValueList;

    For Each RequestHeader In Request.Headers Do

        CurrentKey  = RequestHeader.Key;
        CurrentKeyN = Lower(CurrentKey);

        If Not StrStartsWith(CurrentKeyN, "host") And Not StrStartsWith(CurrentKeyN, "x-amz") Then
            Continue;
        EndIf;

        HeaderString = Lower(CurrentKey);
        HeadersList.Add(HeaderString);

    EndDo;

    HeadersList.SortByValue();

    HeadersString = StrConcat(HeadersList.UnloadValues(), ";");

    Return HeadersString;

EndFunction

Function GetURIString()

    URI = Request.ResourceAddress;
    URI = ?(StrStartsWith(URI, "/"), URI, "/" + URI);

    ParamsStart = StrFind(URI, "?");

    If ParamsStart <> 0 Then
        URI = Left(URI, ParamsStart - 1);
    EndIf;

    Return URI;

EndFunction

Function GetParamsString()

    URI         = Request.ResourceAddress;
    ParamsStart = StrFind(URI, "?");

    If ParamsStart = 0 Then

        ParameterString = "";

    Else

        URILength       = StrLen(URI);
        ParameterString = Right(URI, URILength - ParamsStart);
        ProcessRequestParametersString(ParameterString);

        Request.ResourceAddress = Left(URI, ParamsStart) + ParameterString;

    EndIf;

    Return ParameterString;

EndFunction

Function GetHeadersString()

    HeadersList = New ValueList;

    For Each RequestHeader In Request.Headers Do

        CurrentKey  = RequestHeader.Key;
        CurrentKeyN = Lower(CurrentKey);

        If Not StrStartsWith(CurrentKeyN, "host") And Not StrStartsWith(CurrentKeyN, "x-amz") Then
            Continue;
        EndIf;

        HeaderString = Lower(CurrentKey) + ":" + RequestHeader.Value;
        HeadersList.Add(HeaderString);

    EndDo;

    HeadersList.SortByValue();

    HeadersString = StrConcat(HeadersList.UnloadValues(), Chars.LF);
    HeadersString = HeadersString + Chars.LF;

    Return HeadersString;

EndFunction

Procedure ProcessRequestParametersString(ParameterString)

    ParameterArray = StrSplit(ParameterString, "&");
    ParamsList     = New ValueList();
    ParamsList.LoadValues(ParameterArray);

    ParamsList.SortByValue();
    ParameterArray = ParamsList.UnloadValues();

    For N = 0 To ParameterArray.UBound() Do

        QueryParameter = ParameterArray[N];

        If StrFind(QueryParameter, "=") = 0 Then
            ParameterArray[N] = QueryParameter + "=";
        EndIf;

        ParameterParts = StrSplit(ParameterArray[N], "=");
        LeftPart = ParameterParts[0];
        ParameterParts.Delete(0);
        RightPart = StrConcat(ParameterParts, "=");

        LeftPart  = OPI_ToolsServerCall.GetDecodedString(LeftPart, "URLencoding");
        RightPart = OPI_ToolsServerCall.GetDecodedString(RightPart, "URLencoding");

        ParameterArray[N] = StrTemplate("%1=%2"
            , OPI_ToolsServerCall.GetEncodedString(LeftPart, "URLencoding")
            , OPI_ToolsServerCall.GetEncodedString(RightPart, "URLencoding"));

    EndDo;

    ParameterString = StrConcat(ParameterArray, "&");

EndProcedure

#EndRegion

#Region OAuth

Function AddOAuthV1Header()

    AddLog("AddOAuthV1Header: signature creation");

    OAuthAlgorithm      = AuthData["OAuthAlgorithm"];
    OAuthHashFunction   = AuthData["OAuthHashFunction"];
    OAuthToken          = AuthData["OAuthToken"];
    OAuthSecret         = AuthData["OAuthSecret"];
    OAuthConsumerKey    = AuthData["OAuthConsumerKey"];
    OAuthConsumerSecret = AuthData["OAuthConsumerSecret"];
    OAuthAPIVersion     = AuthData["OAuthAPIVersion"];

    HashingMethod       = OAuthAlgorithm + "-" + OAuthHashFunction;
    CurrentDate         = OPI_Tools.GetCurrentDate();
    AuthorizationHeader = "";
    SignatureString     = "";
    Signature           = "";

    CurrentUNIXDate = OPI_Tools.UNIXTime(CurrentDate);
    CurrentUNIXDate = OPI_Tools.NumberToString(CurrentUNIXDate);

    DataStructure = New Structure;

    If GetSetting("BodyFieldsAtOAuth") Then

        AddLog("AddOAuthV1Header: adding body fields to the signature string");

        GuaranteeBodyCollection();

        For Each Field In RequestBodyCollection Do

            CurrentValue = Field.Value;

            If TypeOf(CurrentValue) = Type("BinaryData") Then
                Continue;
            Else
                OPI_TypeConversion.GetLine(CurrentValue);
            EndIf;

            DataStructure.Insert(Field.Key, CurrentValue);

        EndDo;
    EndIf;

    If ValueIsFilled(RequestURLParams) Then

        AddLog("AddOAuthV1Header: adding URL parameters to the signature string");

        For Each URLParameter In RequestURLParams Do

            DataStructure.Insert(URLParameter.Key, URLParameter.Value);

        EndDo;

    EndIf;

    AddLog("AddOAuthV1Header: updating the signature string with credentials");

    DataStructure.Insert("oauth_consumer_key"    , OAuthConsumerKey);
    DataStructure.Insert("oauth_token"           , OAuthToken);
    DataStructure.Insert("oauth_version"         , OAuthAPIVersion);
    DataStructure.Insert("oauth_signature_method", HashingMethod);
    DataStructure.Insert("oauth_timestamp"       , CurrentUNIXDate);
    DataStructure.Insert("oauth_nonce"           , CurrentUNIXDate);

    EncodingDataStructure = New Structure;
    EncodingType          = "URLencoding";

    For Each TableRow In DataStructure Do

        CurrentKey   = OPI_Tools.GetEncodedString(TableRow.Key, EncodingType);
        CurrentValue = OPI_Tools.GetEncodedString(TableRow.Value, EncodingType);

        EncodingDataStructure.Insert(CurrentKey, CurrentValue);

    EndDo;

    EncodingDataStructure = OPI_Tools.SortStructureByKey(EncodingDataStructure);

    For Each TableRow In EncodingDataStructure Do

        SignatureString = SignatureString
            + TableRow.Key

            + "="
            + TableRow.Value
            + "&";

    EndDo;

    SignatureString = Left(SignatureString, StrLen(SignatureString) - 1);
    SignatureString = Upper(RequestMethod)
        + "&"
        + OPI_Tools.GetEncodedString(RequestURL     , EncodingType)
        + "&"
        + OPI_Tools.GetEncodedString(SignatureString, EncodingType);

    Signature = OPI_Tools.GetEncodedString(OAuthConsumerSecret, EncodingType)
        + "&"
        + OPI_Tools.GetEncodedString(OAuthSecret, EncodingType);

    SignBD      = GetBinaryDataFromString(Signature);
    SignatureBD = GetBinaryDataFromString(SignatureString);

    AddLog("AddOAuthV1Header: ");

    Signature = OPI_Cryptography.CreateSignature(SignBD, SignatureBD, OAuthAlgorithm, OAuthHashFunction);
    Signature = OPI_Tools.GetEncodedString(Base64String(Signature), EncodingType);

    Delimiter = """,";

    AddLog("AddOAuthV1Header: authorization header creation");

    AuthorizationHeader = AuthorizationHeader
        + "OAuth "
        + "oauth_consumer_key=""" + OAuthConsumerKey + Delimiter

        + "oauth_token=""" + OAuthToken + Delimiter

        + "oauth_signature_method=""" + HashingMethod + Delimiter

        + "oauth_timestamp=""" + CurrentUNIXDate + Delimiter

        + "oauth_nonce=""" + CurrentUNIXDate + Delimiter

        + "oauth_version=""" + OAuthAPIVersion + Delimiter

        + "oauth_signature=" + Signature;

    Request.Headers.Insert("Authorization", AuthorizationHeader);

    Return ЭтотОбъект;

EndFunction

#EndRegion

#Region Digest

Function ProcessDigest()

    MainHeader = Response.Headers.Get("WWW-Authenticate");

    If Not ValueIsFilled(MainHeader) Then
        AddLog("ProcessDigest: WWW-Authenticate header not found");
        Return False;
    EndIf;

    If Not StrStartsWith(Lower(TrimAll(MainHeader)), "digest") Then
        AddLog("ProcessDigest: server did not request Digest authorization");
        Return False;
    EndIf;

    MainHeader  = Right(MainHeader, StrLen(MainHeader) - 6);
    HeaderParts = StrSplit(MainHeader, ",", False);
    KeyMap      = New Map;

    For Each Part In HeaderParts Do

        ItemParts = StrSplit(Part, "=");

        If ItemParts.Count() < 2 Then
            Continue;
        EndIf;

        LeftPart = OPI_Tools.RemoveQuotes(TrimAll(ItemParts[0]));

        ItemParts.Delete(0);

        RightPart = OPI_Tools.RemoveQuotes(TrimAll(StrConcat(ItemParts, "=")));

        KeyMap.Insert(LeftPart, RightPart);

    EndDo;

    DigestHeader = FormDigestHeader(KeyMap);

    If DigestHeader = Undefined Or DigestHeader = False Then
        AddLog("ProcessDigest: failed to create header");
        Return False;
    EndIf;

    RequestHeaders.Insert("Authorization", DigestHeader);
    Request.Headers.Insert("Authorization", DigestHeader);

    Return True;

EndFunction

Function FormDigestHeader(Val KeyMap)

    FullAlgorithm = KeyMap.Get("algorithm");

    If FullAlgorithm = Undefined Then
        AddLog("FormDigestHeader: algorithm not found");
    EndIf;

    Algorithm = Lower(FullAlgorithm);

    If StrEndsWith(Algorithm, "-sess") Then
        Algorithm = Left(Algorithm, StrLen(Algorithm) - 5);
        SESS      = True;
    Else
        SESS      = False;
    EndIf;

    If Algorithm = "sha" Or Algorithm = "sha-1" Then

        HashFunc = "SHA1";

    ElsIf Algorithm = "sha-256" Then

        HashFunc = "SHA256";

    ElsIf Algorithm = "md5" Then

        HashFunc = "MD5";

    Else
         AddLog(StrTemplate("FormDigestHeader: hash function not supported - %1", Algorithm));
         Return False;
    EndIf;

    Realm  = KeyMap.Get("realm");
    Nonce  = KeyMap.Get("nonce");
    Qop    = KeyMap.Get("qop");
    Opaque = KeyMap.Get("opaque");

    If Nonce           = AuthLastNonce Then
        AuthNonceCount = AuthNonceCount + 1;
    Else
        AuthLastNonce  = Nonce;
        AuthNonceCount = 1;
    EndIf;

    NonceCount = Format(AuthNonceCount, "ND=10; NLZ=; NG=");
    Cnonce = Left(StrReplace(Lower(New UUID), "-", ""), 16);

    SA1 = StrTemplate("%1:%2:%3", AuthUser, Realm, AuthPassword);

    If SESS Then

        BB1 = OPI_ToolsServerCall.Hash(GetBinaryDataFromString(SA1), HashFunc);
        SB1 = Lower(GetHexStringFromBinaryData(BB1));

        SA1 = StrTemplate("%1:%2:%3", SB1, Nonce, Cnonce);

    EndIf;

    If Qop = "auth-int" Then

        BodySignature     = OPI_ToolsServerCall.Hash(GetRequestBodyAsBinaryData(), HashFunc);
        SignatureAsString = Lower(GetHexStringFromBinaryData(BodySignature));

        SA2 = StrTemplate("%1:%2:%3", RequestMethod, RequestUri, SignatureAsString);

    Else
        SA2 = StrTemplate("%1:%2", RequestMethod, RequestUri);
    EndIf;

    BHA1 = OPI_ToolsServerCall.Hash(GetBinaryDataFromString(SA1), HashFunc);
    BHA2 = OPI_ToolsServerCall.Hash(GetBinaryDataFromString(SA2), HashFunc);

    SHA1 = Lower(GetHexStringFromBinaryData(BHA1));
    SHA2 = Lower(GetHexStringFromBinaryData(BHA2));

    If Not ValueIsFilled(Qop) Then

        SResponse = StrTemplate("%1:%2:%3", SHA1, Nonce, SHA2);

    Else

        SResponse = StrTemplate("%1:%2:%3:%4:%5:%6"
            , SHA1
            , Nonce
            , NonceCount
            , Cnonce
            , Qop
            , SHA2);

    EndIf;

    BResponse = OPI_ToolsServerCall.Hash(GetBinaryDataFromString(SResponse), HashFunc);
    Signature = Lower(GetHexStringFromBinaryData(BResponse));

    Base = StrTemplate("username=""%1"", realm=""%2"", nonce=""%3"", uri=""%4"", response=""%5"", algorithm=%6"
        , AuthUser
        , Realm
        , Nonce
        , RequestUri
        , Signature
        , Upper(FullAlgorithm));

    Strings = New Array;
    Strings.Add(Base);

    If ValueIsFilled(Opaque) Then
        Strings.Add(StrTemplate(", opaque=""%1""", Opaque));
    EndIf;

    If ValueIsFilled(Qop) Then
        Strings.Add(StrTemplate(", qop=""%1"", nc=%2, cnonce=""%3""", Qop, NonceCount, Cnonce));
    EndIf;

    Return StrTemplate("Digest %1", StrConcat(Strings, ""));

EndFunction

#EndRegion

#Region Auxiliary

Function StopExecution(Val ExceptionOnError = False)

    OPI_TypeConversion.GetBoolean(ExceptionOnError);

    IsError = RequestInitialized().Error;

    If IsError And ExceptionOnError Then
        Raise GetLog(True);
    Else
        Return IsError;
    EndIf;

EndFunction

Function RequestInitialized()

    Return ?(ValueIsFilled(Initialized)
        , ЭтотОбъект
        , Error("The request is not initialized. It is necessary to call the Initialize() function before starting work"));

EndFunction

Function Error(Val ErrorText)

    Error = True;

    If BodyTemporaryFile And ValueIsFilled(RequestBodyFile) Then

        Try
            DeleteFiles(RequestBodyFile);
            RequestBodyFile   = Undefined;
            BodyTemporaryFile = False;
        Except
            AddLog("Error: Failed to delete a temporary file on exception");
        EndTry;

    EndIf;

    Return AddLog(ErrorText);

EndFunction

Function AddLog(Val Text)

    OPI_TypeConversion.GetLine(Text);

    Log.Add(Text);

    OPI_Tools.DebugInfo(Text);

    Return ЭтотОбъект;

EndFunction

Function GetSetting(Val SettingKey)
    Return Settings[SettingKey];
EndFunction

Function ProcessAdvancedResponse(Val Body)

    If Not AdvancedResponse Or TypeOf(Body) = TypeOf(ЭтотОбъект) Then
        Return Body;
    EndIf;

    ResponseStructure = New Structure;
    ResponseStructure.Insert("status" , ResponseStatusCode);
    ResponseStructure.Insert("body"   , Body);
    ResponseStructure.Insert("headers", ResponseHeaders);

    Return ResponseStructure;

EndFunction

Function GetSettingsWithFilter(Val CurrentSettings, Val Filter)

    FilterList = New ValueList();
    FilterList.LoadValues(Filter);

    CurrentSettings_ = New Structure;

    For Each Setting In CurrentSettings Do

        If FilterList.FindByValue(Setting.Key) <> Undefined Then
            CurrentSettings_.Insert(Setting.Key, Setting.Value);
        EndIf;

    EndDo;

    Return CurrentSettings_;

EndFunction

Function FormBodyFromCollection()

    If StopExecution() Then Return ЭтотОбъект; EndIf;

    If RequestCollectionProcessing = Undefined Or RequestBody <> Undefined Then
        Return ЭтотОбъект;
    EndIf;

    If RequestCollectionProcessing    = "json" Then
        SetBodyFromString(RequestBodyCollection);
    ElsIf RequestCollectionProcessing = "form" Then
        SetBodyFromString(RequestParametersToString(RequestBodyCollection));
    Else
        Return Error(StrTemplate("FormBodyFromCollection: body processing type error %1", RequestCollectionProcessing));
    EndIf;

    Return ЭтотОбъект;

EndFunction

Procedure SetSetting(Val SettingKey, Val Value)
    Settings[SettingKey] = Value;
EndProcedure

Procedure SetDefaultSettings()

    AddLog("SetDefaultSettings: configuration setting");

    Settings = New Structure;
    Settings.Insert("gzip"                 , True);
    Settings.Insert("SplitArrayParams"     , False);
    Settings.Insert("ArraysSquareBrackets" , False);
    Settings.Insert("URLencoding"          , True);
    Settings.Insert("EncodeRequestBody"    , "utf-8");
    Settings.Insert("BodyFieldsAtOAuth"    , False);
    Settings.Insert("MaxAttempts"          , 0);
    Settings.Insert("MaxRedirects"         , 5);

EndProcedure

Procedure EncodeURLInURL(URL) Export

    Plug = StrTemplate("@#%1#@", String(New UUID));

    URL = StrReplace(URL, "&" , Plug);
    URL = OPI_Tools.GetEncodedString(URL, "URLInURLEncoding");
    URL = StrReplace(URL, Plug, "&");

EndProcedure

Procedure GuaranteeBodyCollection()

    If Not ValueIsFilled(RequestBodyCollection)
        Or Not OPI_Tools.ThisIsCollection(RequestBodyCollection, True) Then

        Try
            RequestBodyCollection = RequestBody;
            OPI_TypeConversion.GetKeyValueCollection(RequestBodyCollection);
        Except
            RequestBodyCollection = New Structure;
        EndTry;

        RequestBodyCollection = ?(ValueIsFilled(RequestBodyCollection), RequestBodyCollection, New Structure);

    EndIf;

EndProcedure

Procedure ResetObjectFields()

    Request                = Undefined;
    Connection             = Undefined;
    Settings               = Undefined;
    Repeats                = Undefined;
    RequestURL             = Undefined;
    RequestServer          = Undefined;
    RequestPort            = Undefined;
    RequestAdress          = Undefined;
    RequestAdressFull      = Undefined;
    RequestSection         = Undefined;
    RequestProtected       = Undefined;
    RequestDomain          = Undefined;
    RequestMethod          = Undefined;
    RequestURLParams       = Undefined;
    RequestBody            = Undefined;
    RequestBodyCollection  = Undefined;
    RequestBodyCurrentSend = Undefined;
    RequestHeaders         = Undefined;
    RequestUser            = Undefined;
    RequestPassword        = Undefined;
    RequestTimeout         = Undefined;
    RequestProxy           = Undefined;
    RequestOutputFile      = Undefined;
    RequestBodyFile        = Undefined;
    RequestBodyStream      = Undefined;
    RequestReadBodyStream  = Undefined;
    RequestReadControl     = Undefined;
    RequestDataWriter      = Undefined;
    RequestDataReader      = Undefined;
    RequestDataType        = Undefined;
    RequestTypeSetManualy  = Undefined;
    RequestPartSize        = Undefined;
    BodyTemporaryFile      = Undefined;
    AuthType               = Undefined;
    AuthData               = Undefined;
    Response               = Undefined;
    ResponseStatusCode     = Undefined;
    ResponseHeaders        = Undefined;
    Multipart              = Undefined;
    Boundary               = Undefined;
    LineSeparator          = Undefined;

EndProcedure

#EndRegion

#EndRegion


#Region Alternate

Function Инициализировать(Val URL = "") Export
    Return Initialize(URL);
EndFunction

Function УстановитьURL(Val URL) Export
    Return SetURL(URL);
EndFunction

Function УстановитьПараметрыURL(Val Значение) Export
    Return SetURLParams(Значение);
EndFunction

Function ДобавитьПараметрURL(Val Имя, Val Значение, Val ИгнорироватьПустой = False) Export
    Return AddURLParameter(Имя, Значение, ИгнорироватьПустой);
EndFunction

Function УстановитьФайлОтвета(Val Значение) Export
    Return SetResponseFile(Значение);
EndFunction

Function УстановитьТипДанных(Val Значение) Export
    Return SetDataType(Значение);
EndFunction

Function УстановитьПрокси(Val Настройки) Export
    Return SetProxy(Настройки);
EndFunction

Function УстановитьТаймаут(Val Значение) Export
    Return SetTimeout(Значение);
EndFunction

Function ПолучитьЛог(Val Строкой = False) Export
    Return GetLog(Строкой);
EndFunction

Function ИспользоватьКодировку(Val Кодировка) Export
    Return UseEncoding(Кодировка);
EndFunction

Function ИспользоватьСжатиеGzip(Val Флаг) Export
    Return UseGzipCompression(Флаг);
EndFunction

Function ИспользоватьПоляТелаВOAuth(Val Флаг) Export
    Return UseBodyFiledsAtOAuth(Флаг);
EndFunction

Function ИспользоватьКодированиеURL(Val Флаг) Export
    Return UseURLEncoding(Флаг);
EndFunction

Function МаксимумПопыток(Val Значение) Export
    Return MaxAttempts(Значение);
EndFunction

Function МаксимумПереадресаций(Val Значение) Export
    Return MaxRedirects(Значение);
EndFunction

Function РазделятьМассивыВURL(Val Флаг, Val КвадратныеСкобки = Undefined) Export
    Return SplitArraysInURL(Флаг, КвадратныеСкобки);
EndFunction

Function ВернутьНастройки(Val Отбор = Undefined) Export
    Return ReturnSettings(Отбор);
EndFunction

Function УстановитьДвоичноеТело(Val Данные, Val УстанавливатьПустое = False) Export
    Return SetBinaryBody(Данные, УстанавливатьПустое);
EndFunction

Function УстановитьСтроковоеТело(Val Данные, Val ЗаписатьBOM = False) Export
    Return SetStringBody(Данные, ЗаписатьBOM);
EndFunction

Function УстановитьJsonТело(Val Данные) Export
    Return SetJsonBody(Данные);
EndFunction

Function УстановитьFormТело(Val Данные) Export
    Return SetFormBody(Данные);
EndFunction

Function ИнициализироватьJsonТело(Val ТипКорня = "Соответствие") Export
    Return InitializeJsonBody(ТипКорня);
EndFunction

Function ИнициализироватьFormТело(Val ТипКорня = "Соответствие") Export
    Return InitializeFormBody(ТипКорня);
EndFunction

Function ВставитьПолеТела(Val КлючПоля, Val ЗначениеПоля, Val ТипЗначения = Undefined) Export
    Return InsertBodyField(КлючПоля, ЗначениеПоля, ТипЗначения);
EndFunction

Function ДобавитьЗначение(Val КлючПоля, Val ЗначениеЭлемента, Val ТипЗначения = Undefined) Export
    Return AddValue(КлючПоля, ЗначениеЭлемента, ТипЗначения);
EndFunction

Function НачатьЗаписьТелаMultipart(ИспользоватьФайл = True, Val Вид = "form-data") Export
    Return StartMultipartBody(ИспользоватьФайл, Вид);
EndFunction

Function ДобавитьФайлMultipartFormData(Val ИмяПоля, Val ИмяФайла, Val Данные, Val ТипДанных = "", Val ИгнорироватьПустой = False) Export
    Return AddMultipartFormDataFile(ИмяПоля, ИмяФайла, Данные, ТипДанных, ИгнорироватьПустой);
EndFunction

Function ДобавитьПолеMultipartFormData(Val ИмяПоля, Val Значение) Export
    Return AddMultipartFormDataField(ИмяПоля, Значение);
EndFunction

Function ДобавитьДанныеRelated(Val Данные, Val ТипДанных, Val IDЧасти = "") Export
    Return AddDataAsRelated(Данные, ТипДанных, IDЧасти);
EndFunction

Function УстановитьЗаголовки(Val Значение, Val ПолнаяЗамена = False) Export
    Return SetHeaders(Значение, ПолнаяЗамена);
EndFunction

Function ДобавитьЗаголовок(Val Имя, Val Значение, Val ИгнорироватьПустой = False) Export
    Return AddHeader(Имя, Значение, ИгнорироватьПустой);
EndFunction

Function ДобавитьBasicАвторизацию(Val Пользователь, Val Пароль) Export
    Return AddBasicAuthorization(Пользователь, Пароль);
EndFunction

Function ДобавитьDigestАвторизацию(Val Пользователь, Val Пароль) Export
    Return AddDigestAuthorization(Пользователь, Пароль);
EndFunction

Function ДобавитьBearerАвторизацию(Val Токен) Export
    Return AddBearerAuthorization(Токен);
EndFunction

Function ДобавитьAWS4Авторизацию(Val AccessKey, Val SecretKey, Val Region, Val Service = "s3") Export
    Return AddAWS4Authorization(AccessKey, SecretKey, Region, Service);
EndFunction

Function ДобавитьOAuthV1Авторизацию(Val Token, Val Secret, Val ConsumerKey, Val ConsumerSecret, Val Версия) Export
    Return AddOAuthV1Authorization(Token, Secret, ConsumerKey, ConsumerSecret, Версия);
EndFunction

Function УстановитьАлгоритмOAuthV1(Val Алгоритм, Val ХешФункция) Export
    Return SetOAuthV1Algorithm(Алгоритм, ХешФункция);
EndFunction

Function ОбработатьЗапрос(Val Метод, Val ВыполнитьСразу = True) Export
    Return ProcessRequest(Метод, ВыполнитьСразу);
EndFunction

Function ВыполнитьЗапрос(Принудительно = False) Export
    Return ExecuteRequest(Принудительно);
EndFunction

Function ПолучитьЧасть(Val ПозицияНачала, Val КоличествоБайт, Val Метод = "GET") Export
    Return GetPart(ПозицияНачала, КоличествоБайт, Метод);
EndFunction

Function ОтправитьДанныеЧастями(Val РазмерЧасти = 5242880, Val Метод = "PUT") Export
    Return SendDataInParts(РазмерЧасти, Метод);
EndFunction

Function ОтправитьЧасть(Val ПозицияНачала, Val КоличествоБайт, Val Метод = "PUT") Export
    Return SendPart(ПозицияНачала, КоличествоБайт, Метод);
EndFunction

Function ВернутьЗапрос(Принудительно = False) Export
    Return ReturnRequest(Принудительно);
EndFunction

Function ВернутьСоединение(Принудительно = False) Export
    Return ReturnConnection(Принудительно);
EndFunction

Function ВернутьОтвет(Val Принудительно = False, Val ИсключениеПриОшибке = False) Export
    Return ReturnResponse(Принудительно, ИсключениеПриОшибке);
EndFunction

Function ВернутьОтветКакJSONКоллекцию(Val ВСоответствие = True, Val ИсключениеПриОшибке = False) Export
    Return ReturnResponseAsJSONObject(ВСоответствие, ИсключениеПриОшибке);
EndFunction

Function ВернутьОтветКакДвоичныеДанные(Val Принудительно = False, Val ИсключениеПриОшибке = False) Export
    Return ReturnResponseAsBinaryData(Принудительно, ИсключениеПриОшибке);
EndFunction

Function ВернутьОтветКакСтроку(Val Принудительно = False, Val ИсключениеПриОшибке = False) Export
    Return ReturnResponseAsString(Принудительно, ИсключениеПриОшибке);
EndFunction

Function ВернутьИмяФайлаТелаОтвета(Val Принудительно = False, Val ИсключениеПриОшибке = False) Export
    Return ReturnResponseFilename(Принудительно, ИсключениеПриОшибке);
EndFunction

Procedure КодироватьURLВURL(URL) Export
    EncodeURLInURL(URL);
EndProcedure

#EndRegion