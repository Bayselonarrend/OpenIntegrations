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

// BSLLS:LatinAndCyrillicSymbolInWord-off
// BSLLS:IncorrectLineBreak-off
// BSLLS:UnusedLocalVariable-off
// BSLLS:UsingServiceTag-off
// BSLLS:UsingSynchronousCalls-off
// BSLLS:CognitiveComplexity-off
// BSLLS:CommonModuleNameClientServer-off

//@skip-check module-structure-top-region
//@skip-check module-structure-method-in-regions
//@skip-check undefined-function-or-procedure
//@skip-check wrong-string-literal-content

#If Not WebClient Then // !OPI

#Region Internal

Procedure AttachAllAddIns() Export

    AddInTemplateList = OPI_ToolsServerCall.GetAddInList();

    For Each AddInTemplate In AddInTemplateList Do
        ConnectComponent(AddInTemplate);
    EndDo;

    OPI_Tools.Pause(1);

EndProcedure

Procedure ConnectComponent(Val AddInName) Export

    Location = StrTemplate("CommonTemplate.%1", AddInName);

    Try

        ComponentType = StrTemplate("AddIn.%1.Main", AddInName);

        //@skip-check module-unused-local-variable
        AddIn = New (ComponentType);

        #If Client Then
            NotifyAboutComponentConnection(AddInName, AddIn);
        #EndIf

    Except
        #If Client Then

            ErrInfo = New CallbackDescription("AfterAddInAttach", ThisObject, AddInName);

            BeginAttachingAddIn(ErrInfo
                , Location
                , AddInName
                , AddInType.Native);

        #Else
            AttachAddIn(Location, AddInName, AddInType.Native);
        #EndIf
    EndTry;

EndProcedure

Procedure UpdateAddInsOnClient(Val AddInsNames) Export

    #If Client Then
        For Each AddInName In AddInsNames Do

            ErrInfo = New CallbackDescription("ConnectComponent", ThisObject, AddInName);
            BeginInstallAddIn(ErrInfo, StrTemplate("CommonTemplate.%1", AddInName));

        EndDo;
    #EndIf

EndProcedure

Function GetAddInVersionsList() Export

    AddInTemplateList = OPI_ToolsServerCall.GetAddInList();
    AddInDataArray    = New Array;

    For Each AddInTemplate In AddInTemplateList Do

        ConfigVersion = OPI_ToolsServerCall.GetAddInVersion(AddInTemplate);
        ClientVersion = Undefined;

        #If Client Then

            AddIn = Undefined;

            Try
                ComponentType = StrTemplate("AddIn.%1.Main", AddInTemplate);
                AddIn         = New (ComponentType);
            Except
                ClientVersion = Undefined;
            EndTry;

            If AddIn <> Undefined Then

                Try
                    ClientVersion = AddIn.Version();
                Except
                    ClientVersion = ErrorDescription();
                EndTry;

            EndIf;

        #EndIf

        ComponentStructure = New Structure;
        ComponentStructure.Insert("AddInName"     , AddInTemplate);
        ComponentStructure.Insert("ConfigVersion" , ConfigVersion);
        ComponentStructure.Insert("ClientVersion" , ClientVersion);

        AddInDataArray.Add(ComponentStructure);

    EndDo;

    Return AddInDataArray;

EndFunction

Function GetAddInsCachePath() Export

    // BSLLS:UsingHardcodePath-off

    Return ?(OPI_Tools.IsWindows()
        , "%APPDATA%\1C\1Cv8\ExtCompT"
        , "~/.1cv8/1C/1Cv8/ExtCompT/");

    // BSLLS:UsingHardcodePath-on

EndFunction

Function AddInUpdateErrorMessage(Val Reason) Export

    Return "The automatic update of OPI add-ins failed. Update them manually."
        + Chars.LF + "In the control panel, open the «AddIns» tab, select the required rows and click «Install AddIns OnClient»."
        + Chars.LF + Reason;

EndFunction

#If Client Then // !OPI

Procedure UpdateAddInsAfterRestart() Export

    Try
        Information    = New SystemInfo;
        AddInsNames    = OPI_ToolsServerCall.GetAddInUpdateJob(Information.ClientID);
        If AddInsNames = Undefined Then
            Return;
        EndIf;

        Errors = New Array;
        For Each AddInName In AddInsNames Do
            Try
                InstallAddInWithoutPrompts(AddInName);
            Except
                Errors.Add(AddInName + ": " + ErrorDescription());
            EndTry;
        EndDo;

        If Errors.Count() > 0 Then
            Message(AddInUpdateErrorMessage(StrConcat(Errors, Chars.LF)));
        EndIf;
    Except
        Message(AddInUpdateErrorMessage(ErrorDescription()));
    EndTry;

EndProcedure

// Installs a bundled OPI add-in in the user profile. Errors do not trigger an installation prompt.
Procedure InstallAddInWithoutPrompts(Val AddInName) Export

    Information = New SystemInfo;
    Platform    = Information.PlatformType;

    If Platform    = PlatformType.Windows_x86 Or Platform = PlatformType.Windows_x86_64 Then
        OS         = "Windows";
    ElsIf Platform = PlatformType.Linux_x86 Or Platform = PlatformType.Linux_x86_64 Then
        OS         = "Linux";
    Else
        Raise "Silent installation requires a Windows or Linux client (x86 or x86-64).";
    EndIf;

    IsX86     = Platform = PlatformType.Windows_x86 Or Platform = PlatformType.Linux_x86;
    AddInFile = OPI_ToolsServerCall.GetAddInFile(AddInName, OS, ?(IsX86, "i386", "x86_64"));

    Delimiter     = GetPathSeparator();
    Directory     = UserDataWorkDir();
    If Not StrEndsWith(Directory, Delimiter) Then
        Directory = Directory + Delimiter;
    EndIf;

    Directory = Directory + StrReplace("../../../ExtCompT/", "/", Delimiter);
    WriteAddInToCache(Directory, AddInFile);

EndProcedure

Procedure AfterAddInAttach(Val Connected, Val AddInName) Export

    AddIn = Undefined;

    If Connected Then

        ComponentType = StrTemplate("AddIn.%1.Main", AddInName);
        AddIn         = New (ComponentType);

    EndIf;

    NotifyAboutComponentConnection(AddInName, AddIn);

EndProcedure

Procedure NotifyAboutComponentConnection(Val AddInName, Val AddIn = Undefined) Export

    If AddIn <> Undefined Then

        Try
            ClientVersion = AddIn.Version();
        Except
            ClientVersion = ErrorDescription();
        EndTry;

    Else
        ClientVersion = Undefined;
    EndIf;

    ConfigVersion = OPI_ToolsServerCall.GetAddInVersion(AddInName);

    CallbackStructure = New Structure();
    CallbackStructure.Insert("AddInName"     , AddInName);
    CallbackStructure.Insert("ClientVersion" , ClientVersion);
    CallbackStructure.Insert("ConfigVersion" , ConfigVersion);

    Notify("OPI_InstallationFinish", CallbackStructure);

EndProcedure

#EndIf // !OPI

#Region Releases

Function GetExtensionName() Export

    Return "OpenIntegrations";

EndFunction

Function GetArtifactLanguage() Export

    Return OPI_Tools.OPILanguage();

EndFunction

Function GetArtifactFileName(ReleasesArchive
    , Val VersionNumber
    , Val ArtifactID
    , Val MirrorID
    , Val Lang = "") Export

    If Not ValueIsFilled(Lang) Then
        Lang = GetArtifactLanguage();
    EndIf;

    Try
        Artifact = GetReleaseArtifact(ReleasesArchive, VersionNumber, ArtifactID, Lang);
    Except
        Raise "Error getting release artifact. Please try again later!";
    EndTry;

    If Artifact = Undefined Then
        Return "";
    EndIf;

    Return Artifact["filename"];

EndFunction

Function DownloadReleaseArtifact(ReleasesArchive
    , Val VersionNumber
    , Val ArtifactID
    , Val MirrorID
    , Val SavePath
    , Val Lang = "") Export

    // !IRPSkip
    DownloadURL = GetArtifactDownloadURL(ReleasesArchive, VersionNumber, ArtifactID, MirrorID, Lang);

    DownloadFileByURL(DownloadURL, SavePath);

    Return "File successfully uploaded";

EndFunction

Function GetArtifactDownloadURL(ReleasesArchive
    , Val VersionNumber
    , Val ArtifactID
    , Val MirrorID
    , Val Lang = "") Export

    If Not ValueIsFilled(Lang) Then
        Lang = GetArtifactLanguage();
    EndIf;

    Artifact = GetReleaseArtifact(ReleasesArchive, VersionNumber, ArtifactID, Lang);

    If Artifact = Undefined Then
        Raise StrTemplate("Artifact %1 (%2) not found for version %3", ArtifactID, Lang, VersionNumber);
    EndIf;

    FileName = Artifact["filename"];

    If MirrorID = "s3" Then

        URL = Artifact["s3Url"];

        If Not ValueIsFilled(URL) Then
            URL = StrTemplate("%1/versions/%2/%3", ReleasesArchive["s3BaseUrl"], VersionNumber, FileName);
        EndIf;

        Return URL;

    ElsIf MirrorID = "yandex" Then

        Return GetYandexDiskDownloadURL(ReleasesArchive, VersionNumber, FileName);

    Else

        URL = Artifact["githubUrl"];

        If Not ValueIsFilled(URL) Then
            URL = StrTemplate("%1/%2/%3", ReleasesArchive["githubDownloadBase"], VersionNumber, FileName);
        EndIf;

        Return URL;

    EndIf;

EndFunction

#EndRegion

#Region InstallationCfe

#If Host Then // !OPI

Function InstallExtensionFromArchive(ReleasesArchive, Val VersionNumber, Val MirrorID, Val Lang = "") Export

    // !IRPSkip
    DownloadURL = GetArtifactDownloadURL(ReleasesArchive, VersionNumber, "cfe", MirrorID, Lang);
    Binary = GetBinaryDataByURL(DownloadURL);

    Return ApplyBinaryExtensionData(Binary);

EndFunction

#EndIf

#EndRegion

#EndRegion

#Region Private

#Region SilentAddInInstallation

#If Client Then

Procedure WriteAddInToCache(Val Directory, Val AddInFile)

    CreateDirectory(Directory);

    // Serialize registry updates across OPI sessions.
    LockFile = New FileStream(Directory + "opi.lock", FileOpenMode.OpenOrCreate);
    Try

        Registry    = New File(Directory + "registry.xml");
        Library     = New File(Directory + AddInFile.Name);
        NewRegistry = AppendToAddInRegistry(Registry, AddInFile.Name);

        If Not Library.Exists() Or New BinaryData(Library.FullName) <> AddInFile.Data Then
            ReplaceCacheFile(Library.FullName, AddInFile.Data);
        EndIf;

        If NewRegistry <> Undefined Then
            ReplaceCacheFile(Registry.FullName, GetBinaryDataFromString(NewRegistry));
        EndIf;

    Except
        LockFile.Close();
        Raise;
    EndTry;
    LockFile.Close();

EndProcedure

Procedure ReplaceCacheFile(Val Path, Val Data)

    TempFile       = Path + "." + String(New UUID) + ".tmp";
    Try
        Data.Write(TempFile);
        MoveFile(TempFile, Path);
    Except
        FileOnDisk = New File(TempFile);
        If FileOnDisk.Exists() Then
            DeleteFiles(TempFile);
        EndIf;
        Raise;
    EndTry;

EndProcedure

Function AppendToAddInRegistry(Val Registry, Val FileName)

    TargetNamespace = "http://v8.1c.ru/8.2/addin/registry";
    Reading         = New XMLReader;
    If Registry.Exists() Then
        Reading.OpenFile(Registry.FullName);
    Else
        Reading.SetString(StrTemplate("<registry xmlns=""%1""/>", TargetNamespace));
    EndIf;

    If Reading.MoveToContent() <> XMLNodeType.StartElement
        Or Reading.LocalName <> "registry" Or Reading.NamespaceURI <> TargetNamespace Then
        Raise "Invalid 1C add-in registry.";
    EndIf;

    Record = New XMLWriter;
    Record.SetString();
    Record.WriteXMLDeclaration();
    Record.WriteCurrent(Reading);

    Level        = 1;
    IsRegistered = False;
    While Reading.Read() Do

        If Reading.NodeType                        = XMLNodeType.StartElement Then
            If Level                               = 1 And Reading.LocalName = "component" And Reading.NamespaceURI = TargetNamespace
                And Reading.AttributeValue("path") = FileName And Reading.AttributeValue("type") = "native" Then
                IsRegistered                       = True;
            EndIf;
            Level                                  = Level + 1;
        ElsIf Reading.NodeType                     = XMLNodeType.EndElement Then
            Level                                  = Level - 1;
            If Level                               = 0 And Not IsRegistered Then
                Record.WriteStartElement("component", TargetNamespace);
                Record.WriteAttribute("path", FileName);
                Record.WriteAttribute("type", "native");
                Record.WriteEndElement();
            EndIf;
        EndIf;
        Record.WriteCurrent(Reading);

    EndDo;

    Reading.Close();
    RegistryText = Record.Close();
    Return ?(IsRegistered, Undefined, RegistryText);

EndFunction

#EndIf

#If Host Then

Function GetAddInUpdateJob(Val ClientID) Export

    Key    = String(ClientID);
    Job    = SystemSettingsStorage.Load("OPI/AddInUpdate", Key);
    If Job = Undefined Then
        Return Undefined;
    EndIf;

    // The job runs once. If it fails, the user updates the add-ins manually.
    SystemSettingsStorage.Delete("OPI/AddInUpdate", Key, UserName());
    If Job.VersionNumber <> OPI_Tools.OPIVersion() Then
        Raise "The active extension version differs from the version selected in the panel.";
    EndIf;

    Return Job.AddInsNames;

EndFunction

Function GetAddInFile(Val AddInName, Val OS, Val Architecture) Export

    If OPI_ToolsServerCall.GetAddInList().Find(AddInName) = Undefined Then
        Raise "Unknown OPI add-in.";
    EndIf;

    Template  = GetCommonTemplate(AddInName);
    Archive   = New ZipFileReader;
    Archive.Open(Template.OpenStreamForRead());
    Directory = GetTempFileName();

    Try
        Manifest    = Archive.Items.Find("MANIFEST.XML");
        If Manifest = Undefined Then
            Raise "The add-in archive does not contain MANIFEST.XML.";
        EndIf;

        Archive.Extract(Manifest, Directory, ZIPRestoreFilePathsMode.DontRestore);
        Path     = Directory + GetPathSeparator();
        FileName = FindLibraryInManifest(Path + Manifest.Name, OS, Architecture);
        Element  = Archive.Items.Find(FileName);

        If Element                            = Undefined Or Element.FullName <> FileName
            Or Not StrStartWith(FileName, "AddIn_" + AddInName + "_")
            Or Not StrEndsWith(FileName, ?(OS = "Windows", ".dll", ".so"))
            Or StrFind(FileName, "/") > 0 Or StrFind(FileName, "\") > 0 Or StrFind(FileName, ":") > 0 Then
            Raise "Invalid library name in the add-in archive.";
        EndIf;

        Archive.Extract(Element, Directory, ZIPRestoreFilePathsMode.DontRestore);
        Data              = New BinaryData(Path + FileName);
    Except
        Archive.Close();
        TempDirectoryPath = New File(Directory);
        If TempDirectoryPath.Exists() Then
            DeleteFiles(Directory);
        EndIf;
        Raise;
    EndTry;

    Archive.Close();
    DeleteFiles(Directory);
    Return New Structure("Name, Data", FileName, Data);

EndFunction

Function FindLibraryInManifest(Val Path, Val OS, Val Architecture)

    Reading                                    = New XMLReader;
    Reading.OpenFile(Path);
    While Reading.Read() Do
        If Reading.NodeType                    = XMLNodeType.StartElement And Reading.LocalName = "component"
            And Reading.AttributeValue("type") = "native"
            And Reading.AttributeValue("os")   = OS And Reading.AttributeValue("arch") = Architecture Then
            FileName                           = Reading.AttributeValue("path");
            Reading.Close();
            Return FileName;
        EndIf;
    EndDo;
    Reading.Close();

    Raise "The template has no library for this platform.";

EndFunction

#EndIf

#EndRegion

Procedure DownloadFileByURL(Val URL, Val SavePath)

    OPI_TypeConversion.GetLine(URL);
    OPI_TypeConversion.GetLine(SavePath);

    Timeout = 300;

    OPI_HTTPRequests.NewRequest()
        .Initialize(URL)
        .SetTimeout(Timeout)
        .SetResponseFile(SavePath)
        .ProcessRequest("GET")
        .ReturnResponse(, True);

EndProcedure

Function GetReleaseArtifact(ReleasesArchive, Val VersionNumber, Val ArtifactID, Val Lang)

    Release = FindReleaseDataInArchive(ReleasesArchive, VersionNumber);

    If Release = Undefined Then
        Return Undefined;
    EndIf;

    Artifacts = Release["artifacts"];

    If TypeOf(Artifacts) <> Type("Array") Then
        Return Undefined;
    EndIf;

    For Each Artifact In Artifacts Do

        If Artifact["id"] = ArtifactID And Artifact["lang"] = Lang Then
            Return Artifact;
        EndIf;

    EndDo;

    Return Undefined;

EndFunction

Function FindReleaseDataInArchive(ReleasesArchive, Val VersionNumber)

    Versions = ReleasesArchive["versions"];

    If TypeOf(Versions) <> Type("Array") Then
        Return Undefined;
    EndIf;

    For Each Release In Versions Do

        If Release["version"] = VersionNumber Then
            Return Release;
        EndIf;

    EndDo;

    Return Undefined;

EndFunction

Function GetYandexDiskDownloadURL(ReleasesArchive, Val VersionNumber, Val FileName)

    PublicKey = ReleasesArchive["yandexDiskPublicKey"];

    If Not ValueIsFilled(PublicKey) Then
        Raise "The public key for Yandex.Disk is not specified in the releases archive";
    EndIf;

    Timeout = 60;

    Parameters = New Structure;
    Parameters.Insert("public_key", PublicKey);
    Parameters.Insert("path"      , StrTemplate("/%1/%2", VersionNumber, FileName));

    Response = OPI_HTTPRequests.NewRequest()
        .Initialize("https://cloud-api.yandex.net/v1/disk/public/resources/download")
        .SetURLParams(Parameters)
        .SetTimeout(Timeout)
        .ProcessRequest("GET")
        .ReturnResponseAsJSONObject(True, True);

    Response = OPI_AdvancedCall.NormalizeIntermediateResult(Response);

    URL = Response["href"];

    If Not ValueIsFilled(URL) Then

        ResponseData = Response;

        If TypeOf(Response) = Type("Structure") Or TypeOf(Response) = Type("Map") Then

            If Response["result"] = True Then
                ResponseData      = Response["data"];
            EndIf;

        EndIf;

        If TypeOf(ResponseData) = Type("Structure") Or TypeOf(ResponseData) = Type("Map") Then
            URL                 = ResponseData["href"];
        EndIf;

    EndIf;

    If Not ValueIsFilled(URL) Then
        Raise "Unable to get the download link from Yandex.Disk";
    EndIf;

    Return URL;

EndFunction

Function GetBinaryDataByURL(Val URL)

    OPI_TypeConversion.GetLine(URL);

    Timeout = 300;

    Return OPI_HTTPRequests.NewRequest()
        .Initialize(URL)
        .SetTimeout(Timeout)
        .ProcessRequest("GET")
        .ReturnResponseAsBinaryData(, True);

EndFunction

#If Host Then // !OPI

Function ApplyBinaryExtensionData(Val Binary)

    Result = New Structure;
    Result.Insert("Success"        , False);
    Result.Insert("Message"        , "");
    Result.Insert("RequiresRestart", False);

    ExtensionOPI = FindExtensionOPI();

    If ExtensionOPI = Undefined Then

        // BSLLS:UsingExternalCodeTools-off
        ExtensionOPI = ConfigurationExtensions.Create();
        // BSLLS:UsingExternalCodeTools-on

    EndIf;

    CheckExtensionApplication(Binary, ExtensionOPI);

    ExtensionOPI.SafeMode = False;
    ExtensionOPI.Write(Binary);

    Result.Success         = True;
    Result.RequiresRestart = True;
    Result.Message         = "Extension installed. A restart of the session is required to apply the changes.";

    Return Result;

EndFunction

Function FindExtensionOPI()

    Found = ConfigurationExtensions.Get(New Structure("Name", GetExtensionName()));

    If Found.Count() = 0 Then
        Return Undefined;
    EndIf;

    Return Found[0];

EndFunction

Procedure CheckExtensionApplication(Val Data, Val Extension)

    InstallationProblems = Extension.CheckCanApply(Data);

    For Each Problem In InstallationProblems Do

        Description = Problem["Description"];

        If Problem.Importance = ImportanceOfExtensionConfigurationApplicationProblem.Critical Then
            Raise Description;
        EndIf;

    EndDo;

EndProcedure

#EndIf

#EndRegion

#EndIf // !OPI
