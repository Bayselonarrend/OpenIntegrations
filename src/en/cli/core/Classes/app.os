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

Var Debugging; // Flag output debug information
Var Testing; // Flag disconnection of sending data after processing

Var Parser; // Object parser incoming data 
Var OPIObject; // Object work with methods OPI
Var Help; // Object output reference information

Var WriteFromFunction; // Record in file not need, that as performed inside primary functions
Var OutputFile; // Path redirection output in file

Var CurrentCommand; // Name current commands
Var CurrentMethod;
Var CurrentIndex;

Var OintTemplate;     
Var PackagesDirectory;
Var ApplicationDirectory;
Var AccessTemplate;
Var Responsible;       

#Region Private

#Region Main

Procedure MainHandler()
	
	Debugging = True;
	Testing = False;
	WriteFromFunction = False;

	SetEnvironmentVariable("OINT_CLI", "YES");

	DefinePathsTemplates();
	
	Parser = LoadScript(StrTemplate(AccessTemplate, "env/Classes/CommandLineArgumentParser.os"));
	OPIObject = LoadScript(StrTemplate(AccessTemplate, "data/Classes/LibraryComposition.os"));

	OPIObject.SetDirectories(PackagesDirectory, ApplicationDirectory);

	AttachScript(StrTemplate(AccessTemplate, "help/Classes/Help.os"), "Help");
	Help = New Help(AccessTemplate, OPIObject);
	
	DetermineCurrentCommandMethod();
	FormParameterSet();

	Result = Parser.Parse(CommandLineArguments);
	ExecuteCommandProcessing(Result);

EndProcedure

Procedure DetermineCurrentCommandMethod()

	ArgsCount = CommandLineArguments.Count();

	If ArgsCount > 0 Then
		CurrentCommand = CommandLineArguments[0];
	Else
		CurrentCommand = Undefined;
	EndIf;

	If ArgsCount > 1 Then

		CurrentMethod = CommandLineArguments[1];

		If StrStartsWith(CurrentMethod, "-") Then
			CurrentMethod = Undefined;
		EndIf;

	Else
		CurrentMethod = Undefined;
	EndIf;
	
EndProcedure

Procedure FormParameterSet()

	If CurrentCommand = Undefined Then
		Help.DisplayStartPage();
		Return;
	EndIf;
	
	Command = Parser.CommandDescription(CurrentCommand);

	Parser.AddPositionalCommandParameter(Command, "Method");
	
	ParameterArray = AddMethodParams(Command, Parser);

	If ParameterArray.Find("--out") = Undefined Then
		Parser.AddNamedCommandParameter(Command, "--out");
	Else
		WriteFromFunction = True;
	EndIf;

	Parser.AddNamedCommandParameter(Command, "--config");

	Parser.AddCommandFlagParameter(Command, "--help");
	Parser.AddCommandFlagParameter(Command, "--debug");
	Parser.AddCommandFlagParameter(Command, "--test");

	Parser.AddCommand(Command);

EndProcedure

Procedure ExecuteCommandProcessing(Val Data)
	
	CurrentCommand = Data["Command"];
	Parameters = Data["ParameterValues"];
	Output		 = "";

	SetDebugMode(Parameters);
	SetTestMode(Parameters);
	SetOutputFile(Parameters);
	DisplayAdditionalInformation(Parameters);

	Try
			
		Output = GetProcessingResult(Parameters);

		ProcessJSONOutput(Output);
		ReportResult(Output, MessageStatus.Attention);

	Except
		HandleErrorOutput(Output, ErrorInfo());
	EndTry;
	
EndProcedure

Function GetProcessingResult(Val Parameters)

	If CurrentCommand = "hashsum" Then

		AttachExecutor();
		Return Responsible.GetLastBuildHashSum();

	EndIf;

	Method = TrimAll(Parameters["Method"]);
	Response = "Function Returned Empty Value";

	NumberOfStandardParameters = 4;

	If Not ValueIsFilled(Method) Or Method = "--help" Then
		Help.DisplayMethodHelp(CurrentCommand);
	EndIf;

	Configuration = Parameters["--config"];

	If Configuration <> Undefined Then

		If Configuration = "" Then
			Help.OutputSettingsHelp(CurrentCommand, Method);
		EndIf;

	EndIf;

	If Parameters.Count() = NumberOfStandardParameters Or Parameters["--help"] Then
		Help.DisplayParameterHelp(CurrentCommand, Method);
	EndIf;

	ExecutionStructure = OPIObject.FormMethodCallString(Parameters, CurrentCommand, Method);

	If ExecutionStructure["Error"] Then
		Help.DisplayExceptionMessage(ExecutionStructure["Result"], OutputFile);
	Else
		ExecutionText = ExecutionStructure["Result"];
	EndIf;

	If Debugging Or Testing Then
		Message(ExecutionText, MessageStatus.Attention);
	EndIf;

	If Not Testing Then
		AttachExecutor();
		Responsible.ExecuteScript(ExecutionText, Response, Configuration);
	EndIf;

	Return Response;
	
EndFunction

#EndRegion

#Region Auxiliary

Function AddMethodParams(Command, Parser)
	
	ParameterArray = New Array;

	If Not ValueIsFilled(CurrentMethod) Then
		Return	ParameterArray;
	EndIf;

	MethodData = OPIObject.GetMethodData(CurrentCommand, CurrentMethod);
	
	If Not ValueIsFilled(MethodData) Then
		Help.DisplayExceptionMessage("Method", OutputFile);
	EndIf;

	MethodParameters = MethodData["params"];

	For Each Parameter In MethodParameters Do

		FullName = Parameter["name"];
		ShortName = Parameter["short"];

		Parser.AddNamedCommandParameter(Command, FullName);
		Parser.AddNamedCommandParameter(Command, ShortName);

		ParameterArray.Add(FullName);

	EndDo;

	Return ParameterArray;

EndFunction

Function WriteValueToFile(Val Value, Val Path)

	StandardUnit = 1024;
	DataUnit = StandardUnit * StandardUnit;

	If Not WriteFromFunction Then
		PrepareRecord(Value, Path);
	EndIf;

	RecordedFile = New File(Path);

	If RecordedFile.Exists() Then

		Return StrTemplate("File with size %1 MB was recorded in %2"
			, String(Round(RecordedFile.Size() / DataUnit, 3)) 
			, RecordedFile.FullName);

	Else
		Raise "File was not saved! Use the --debug flag for more information";
	EndIf;

EndFunction

Function EmptyOutput(Output)

	If TypeOf(Output) = Type("BinaryData") Then
		Return Output.Size() = 0;
	Else
		Return Not ValueIsFilled(Output);
	EndIf;
	
EndFunction

Function JSONString(Val Data)

    LineBreak = JSONLineBreak.Windows;

    JSONParameters = New JSONWriterSettings(LineBreak
        , " "
        , True
        , JSONCharactersEscapeMode["None"]
        , False
        , False
        , False
        , False);

    Try

        JSONWriter = New JSONWriter;
        JSONWriter.SetString(JSONParameters);

        WriteJSON(JSONWriter, Data);
        Return JSONWriter.Close();

    Except
        Return "NOT JSON: " + String(Data);
    EndTry;

EndFunction

Procedure DefinePathsTemplates()

	CurrentDirectory = CurrentScript().Path;
	CurrentDirectory = StrReplace(CurrentDirectory, "\", "/");

	PathParts = StrSplit(CurrentDirectory, "/");
	PathParts.Delete(PathParts.UBound());
	PathParts.Delete(PathParts.UBound());

	ApplicationDirectory = StrConcat(PathParts, "/");
	AccessTemplate = ApplicationDirectory + "/%1";

	PathParts.Delete(PathParts.UBound());

	PackagesDirectory = StrConcat(PathParts, "/");

EndProcedure

Function PrepareCLIOutput(Val Data)

	If Data = Undefined Then
		Return Data;
	EndIf;

	DataType = TypeOf(Data);

	If DataType = Type("BinaryData") Then
		Return "BASE64:" + GetBase64StringFromBinaryData(Data);
	EndIf;

	If (DataType = Type("Structure") Or DataType = Type("Map"))
		And Data.Count() = 1
		And ((DataType = Type("Structure") And Data.Property("BYTES"))
		Or (DataType = Type("Map") And Data.Get("BYTES") <> Undefined))
		And TypeOf(Data["BYTES"]) = Type("BinaryData") Then
		Return New Structure("BYTES", GetBase64StringFromBinaryData(Data["BYTES"]));
	EndIf;

	If DataType = Type("Array") Then

		Result = New Array;

		For Each Element In Data Do
			Result.Add(PrepareCLIOutput(Element));
		EndDo;

		Return Result;

	EndIf;

	If DataType = Type("Structure") Or DataType = Type("Map") Then

		Result = New(DataType);

		For Each Pair In Data Do
			Result.Insert(Pair.Key, PrepareCLIOutput(Pair.Value));
		EndDo;

		Return Result;

	EndIf;

	Return Data;

EndFunction

Procedure ProcessJSONOutput(Output)
	
	If EmptyOutput(Output) Then
		Output = New Structure;
	EndIf;

	If TypeOf(Output) = Type("Structure")
		Or TypeOf(Output) = Type("Map")
		Or TypeOf(Output) = Type("Array") Then
	
		Output = JSONString(PrepareCLIOutput(Output));

	EndIf;

EndProcedure

Procedure SetDebugMode(Val Parameters)

	If Parameters["--debug"] Then
		Debugging = True;
		EnvironmentVariable = "YES";
	Else
		Debugging = False;
		EnvironmentVariable = "NO"
	EndIf;

	SetEnvironmentVariable("OINT_DEBUG", EnvironmentVariable);

EndProcedure

Procedure SetTestMode(Val Parameters)

	If Parameters["--test"] Then
		Testing = True;
	Else
		Testing = False;
	EndIf;

EndProcedure

Procedure SetOutputFile(Val Parameters)

	Output = Parameters["--out"];

	If ValueIsFilled(Output) Then
		OutputFile = Output;
	EndIf;

EndProcedure

Procedure DisplayAdditionalInformation(Parameters)

	If Debugging Or Testing Then

		For each IntroductoryParameter In Parameters Do
			Message(IntroductoryParameter.Key + " : " + IntroductoryParameter.Value);	
		EndDo;

    EndIf;
	
EndProcedure

Procedure HandleErrorOutput(Output, ErrorInfo)

	Information = "";
	If ValueIsFilled(Output) Then

		If Debugging Or Testing Then
			Information = DetailErrorDescription(ErrorInfo);
		EndIf;

		ReportResult(Output);
	Else

		If Debugging Or Testing Then
			Information = DetailErrorDescription(ErrorInfo);
		Else
			Information = BriefErrorDescription(ErrorInfo);
		EndIf;
	
	EndIf;
	
	Help.DisplayExceptionMessage(Information, OutputFile);
	
EndProcedure

Procedure ReportResult(Val Text, Val Status = "")

	If Not ValueIsFilled(Status) Then
		Status = MessageStatus.WithoutStatus;
	EndIf;

	If ValueIsFilled(OutputFile) Then
		
		OutputFileNormalized = TrimAll(String(OutputFile));

		AsRepresentation = StrStartsWith(OutputFileNormalized, "_") 
			And StrEndsWith(OutputFileNormalized, "_");
		
		If AsRepresentation Then
			
			Text = GetBinaryDataRepresentation(Text, OutputFileNormalized);
			
		Else
			
			Text = WriteValueToFile(Text, OutputFileNormalized);

		EndIf;

	ElsIf TypeOf(Text) = Type("BinaryData") Then

		Text = "It Seems Binary Data Was Received in Response! Next time, use the --out option to specify the path for saving";
		Status = MessageStatus.Information;

	Else 
		Text = String(Text);
	EndIf;

    Message(Text, Status);
	
EndProcedure

Procedure AttachExecutor()

	If Responsible = Undefined Then

		CurrentScriptFolder = StrReplace(CurrentScript().Path, "\", "/");

		ExecutorPath = StrTemplate("%1/%2"
			, CurrentScriptFolder
			, "internal/Modules/Executor.os");

		Responsible = LoadScript(ExecutorPath);

	EndIf;

EndProcedure

Procedure PrepareRecord(Value, Path)

	Value = ?(TypeOf(Value) = Type("BinaryData"), Value, String(Value));

	If TypeOf(Value) = Type("String") Then 

		PossibleFile = New File(Value);

		If PossibleFile.Exists() Then
			Path = Value;
		Else
			Value = GetBinaryDataFromString(Value);
	    EndIf;

	EndIf;

	If TypeOf(Value) = Type("BinaryData") Then
        Value.Write(Path);
	EndIf;

EndProcedure

Function GetBinaryDataRepresentation(Val Text, Val OutputFile)

	Value = ?(TypeOf(Text) = Type("BinaryData"), Text, GetBinaryDataFromString(String(Text)));
	
	If OutputFile = "_base64_" Then
		Representation = GetBase64StringFromBinaryData(Value);
	ElsIf OutputFile = "_utf8_" Then
		Representation = GetStringFromBinaryData(Value);
	ElsIf OutputFile = "_hex_" Then
		Representation = GetHexStringFromBinaryData(Value);
	Else
		Representation = WriteValueToFile(Value, OutputFile);
	EndIf;
	
	Return Representation;
	
EndFunction

#EndRegion

#EndRegion

Try
	MainHandler();	
Except
	
	If Debugging Then
		Information = DetailErrorDescription(ErrorInfo());
	Else
		Information = ErrorInfo().Description;
	EndIf;

	Try
		Help.DisplayExceptionMessage(Information, OutputFile);	
	Except
		Raise Information
	EndTry;

EndTry;
