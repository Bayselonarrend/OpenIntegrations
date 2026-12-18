// OneScript: ./OInt/api/vk/Modules/OPI_VK.os
// Lib: VK
// CLI: vk
// Keywords: vk, vkontakte

// DocsCategory: Messenger
// DocsNameRU: VK
// DocsNameEN: VK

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
// If you do not know where to start, find the GetStandardParameters method()
// and read its description

// BSLLS:NumberOfOptionalParams-off
// BSLLS:LatinAndCyrillicSymbolInWord-off
// BSLLS:IncorrectLineBreak-off
// BSLLS:NumberOfOptionalParams-off
// BSLLS:UsingServiceTag-off
// BSLLS:UnusedLocalVariable-off
// BSLLS:UsingSynchronousCalls-off
// BSLLS:MagicNumber-off
// BSLLS:LineLength-off
// BSLLS:CommonModuleNameClientServer-off

//@skip-check method-too-many-params
//@skip-check wrong-string-literal-content
//@skip-check module-structure-top-region
//@skip-check module-structure-method-in-regions
//@skip-check wrong-string-literal-content

#Use "../../../tools/main"
#Use "../../../tools/http"

#Region Public

#Region Authorization

// Create token retrieval link
// Getting a link for interactive token retrieval (access_token), which is necessary
// for further actions. After access is granted, the token is passed in the address of the page opened for redirection
//
// Parameters:
// app_id - String, Number - app_id from application settings - app
//
// Returns:
// String - URL to go to in the browser
Function CreateTokenRetrievalLink(Val App_id) Export

    OPI_TypeConversion.GetLine(App_id);

    Return "https://oauth.vk.com/authorize?client_id=" + App_id
        + "&scope=offline,wall,groups,photos,stats,stories,ads,market,video"
        + "&v=" + APIVersion()
        + "&response_type=token&redirect_uri=https://api.vk.com/blank.html";

EndFunction

// Get auth parameters
// Gets the authorization parameters structure. It can be passed to the Parameters of any library method
//
// Parameters:
// GroupID   - String, Number - Group ID   - group
// AppID     - String, Number - App ID     - app
// AuthToken - String         - Auth token - token
//
// Returns:
// Structure - Request parameters with the access_token, from_group, group_id, owner_id, v and app_id keys
Function GetAuthParameters(Val GroupID, Val AppID, Val AuthToken) Export

    String_ = "String";

    OPI_TypeConversion.GetLine(GroupID);
    OPI_TypeConversion.GetLine(AppID);
    OPI_TypeConversion.GetLine(AuthToken);

    AuthParameters = New Structure;

    OPI_Tools.AddField("v"           , APIVersion()  , String_, AuthParameters);
    OPI_Tools.AddField("from_group"  , "1"           , String_, AuthParameters);
    OPI_Tools.AddField("group_id"    , GroupID       , String_, AuthParameters);
    OPI_Tools.AddField("owner_id"    , "-" + GroupID , String_, AuthParameters);
    OPI_Tools.AddField("app_id"      , AppID         , String_, AuthParameters);
    OPI_Tools.AddField("access_token", AuthToken     , String_, AuthParameters);

    Return AuthParameters;

EndFunction

#EndRegion

#Region CommunityManagement

// Create post
// Creates a post with images. Images are uploaded to the VK server and attached to the post.
// If the image upload failed, returns the upload server response
//
// Note:
// Methods in the API documentation: [photos.getWallUploadServer](@dev.vk.ru/ru/method/photos.getWallUploadServer), [photos.saveWallPhoto](@dev.vk.ru/ru/method/photos.saveWallPhoto), [wall.post](@dev.vk.ru/ru/method/wall.post)
//
// Parameters:
// Text          - String                      - Post text                                                   - text
// ImageArray    - Array of String, BinaryData - Array of images or a single image: path, URL or binary data - pictures
// Advertisement - Boolean                     - Attribute "Is advertisement"                                - ad
// LinkUnderPost - String                      - Link (URL) under the post                                   - url
// Parameters    - Structure Of String         - Authorization parameters. See GetAuthParameters             - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreatePost(Val Text
    , Val ImageArray
    , Val Advertisement = False
    , Val LinkUnderPost = ""
    , Val Parameters = "") Export

    OPI_TypeConversion.GetCollection(ImageArray);

    Parameters_      = GetStandardParameters(Parameters);
    AttachmentsArray = New Array;

    For Each PostImage In ImageArray Do

        // !IRPSkip
        // !IRPSkip
        // !IRPSkip
        PostPhoto = GetImageMap(PostImage, Parameters_, "Post");

        PhotoOwner = OPI_Tools.GetOr(PostPhoto, "owner_id", Undefined);
        PhotoID    = OPI_Tools.GetOr(PostPhoto, "id", Undefined);

        If PhotoOwner = Undefined Or PhotoID = Undefined Then
            Return PostPhoto;
        EndIf;

        AttachmentsArray.Add(StrTemplate("photo%1_%2"
            , OPI_Tools.NumberToString(PhotoOwner)
            , OPI_Tools.NumberToString(PhotoID)));

    EndDo;

    Return CreateCompositePost(Text, AttachmentsArray, Advertisement, LinkUnderPost, Parameters);

EndFunction

// Create composite post
// Creates a post based on an array of object IDs (images, videos, etc.). The link under the post is added as a separate attachment
//
// Note:
// Method at API documentation: [wall.post](@dev.vk.ru/ru/method/wall.post)
//
// Parameters:
// Text          - String              - Post text                                       - text
// Objects       - Array of String     - Array of identifiers like photo123_123          - objects
// Advertisement - Boolean             - Attribute "Is advertisement"                    - ad
// LinkUnderPost - String              - Link (URL) under the post                       - url
// Parameters    - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateCompositePost(Val Text
    , Val Objects
    , Val Advertisement = False
    , Val LinkUnderPost = ""
    , Val Parameters = "") Export

    OPI_TypeConversion.GetLine(LinkUnderPost);
    OPI_TypeConversion.GetBoolean(Advertisement);
    OPI_TypeConversion.GetArray(Objects);

    Parameters_ = GetStandardParameters(Parameters);
    Attachments = New Array;

    For Each Object In Objects Do
        Attachments.Add(OPI_Tools.NumberToString(Object));
    EndDo;

    If ValueIsFilled(LinkUnderPost) Then
        Attachments.Add(LinkUnderPost);
    EndIf;

    OPI_Tools.AddField("message"    , Text                  , "String", Parameters_);
    OPI_Tools.AddField("attachments", StrConcat(Attachments , ",")    , "String", Parameters_);

    Parameters_.Insert("mark_as_ads", ?(Advertisement, 1, 0));

    Return ExecuteAPIMethod("wall.post", Parameters_);

EndFunction

// Delete post
// Deletes a post by ID
//
// Note:
// Method at API documentation: [wall.delete](@dev.vk.ru/ru/method/wall.delete)
//
// Parameters:
// PostID     - String, Number      - Post ID                                         - post
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeletePost(Val PostID, Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);
    OPI_Tools.AddField("post_id", PostID, "String", Parameters_);

    Return ExecuteAPIMethod("wall.delete", Parameters_);

EndFunction

// Create poll
// Creates a poll with answer options and publishes it as a post. The image, if passed, is uploaded to the wall and attached to the post
//
// Note:
// Methods in the API documentation: [polls.create](@dev.vk.ru/ru/method/polls.create), [wall.post](@dev.vk.ru/ru/method/wall.post)
//
// Parameters:
// Question     - String              - Poll question                                   - question
// AnswersArray - Array of String     - Array of answer options                         - options
// Image        - String, BinaryData  - Post image with poll                            - picture
// Text         - String              - Post text                                       - text
// Parameters   - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON of the VK response to publishing a post with a poll
Function CreatePoll(Val Question, Val AnswersArray, Val Image = "", Val Text = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Question);
    OPI_TypeConversion.GetLine(Text);
    OPI_TypeConversion.GetArray(AnswersArray);

    PollParameters = GetStandardParameters(Parameters);

    PollParameters.Insert("question"    , Question);
    PollParameters.Insert("is_anonymous", 1);
    PollParameters.Insert("is_multiple" , 0);
    PollParameters.Insert("add_answers" , OPI_Tools.JSONString(AnswersArray, , False));

    Poll = ExecuteAPIMethod("polls.create", PollParameters);

    PollOwner = OPI_Tools.GetOr(Poll, "response.owner_id", Undefined);
    PollID    = OPI_Tools.GetOr(Poll, "response.id", Undefined);

    If PollOwner = Undefined Or PollID = Undefined Then
        Return Poll;
    EndIf;

    AttachmentsArray = New Array;
    AttachmentsArray.Add(StrTemplate("poll%1_%2"
        , OPI_Tools.NumberToString(PollOwner)
        , OPI_Tools.NumberToString(PollID)));

    PostParameters = GetStandardParameters(Parameters);

    If ValueIsFilled(Image) Then

        OPI_TypeConversion.GetBinaryData(Image);

        // !IRPSkip
        // !IRPSkip
        // !IRPSkip
        PostPhoto = GetImageMap(Image, PostParameters, "Post");

        PhotoOwner = OPI_Tools.GetOr(PostPhoto, "owner_id", Undefined);
        PhotoID    = OPI_Tools.GetOr(PostPhoto, "id", Undefined);

        If PhotoOwner = Undefined Or PhotoID = Undefined Then
            Return PostPhoto;
        EndIf;

        AttachmentsArray.Add(StrTemplate("photo%1_%2"
            , OPI_Tools.NumberToString(PhotoOwner)
            , OPI_Tools.NumberToString(PhotoID)));

    EndIf;

    OPI_Tools.AddField("message", Text, "String", PostParameters);
    PostParameters.Insert("attachments", StrConcat(AttachmentsArray, ","));

    Return ExecuteAPIMethod("wall.post", PostParameters);

EndFunction

// Create album
// Creates an album for storing images. Only community administrators can upload images to the album
//
// Note:
// Method at API documentation: [photos.createAlbum](@dev.vk.ru/ru/method/photos.createAlbum)
//
// Parameters:
// Name        - String              - Album name                                      - title
// Description - String              - Album description                               - description
// Parameters  - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateAlbum(Val Name, Val Description = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Name);
    OPI_TypeConversion.GetLine(Description);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Insert("title"                , Name);
    Parameters_.Insert("description"          , Description);
    Parameters_.Insert("upload_by_admins_only", 1);

    Return ExecuteAPIMethod("photos.createAlbum", Parameters_);

EndFunction

// Delete album
// Deletes a previously created album
//
// Note:
// Method at API documentation: [photos.deleteAlbum](@dev.vk.ru/ru/method/photos.deleteAlbum)
//
// Parameters:
// AlbumID    - String, Number      - Album ID                                        - album
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteAlbum(Val AlbumID, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(AlbumID);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("album_id", AlbumID);

    Return ExecuteAPIMethod("photos.deleteAlbum", Parameters_);

EndFunction

// Create story
// Creates a story from an image
//
// Note:
// Methods in the API documentation: [stories.getPhotoUploadServer](@dev.vk.ru/ru/method/stories.getPhotoUploadServer), [stories.save](@dev.vk.ru/ru/method/stories.save)
//
// Parameters:
// Image      - String, BinaryData  - Story background                                - picture
// URL        - String              - URL for button under the story                  - url
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateStory(Val Image, Val URL = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(URL);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Insert("link_text"  , "more");
    Parameters_.Insert("link_url"   , URL);
    Parameters_.Insert("add_to_news", "1");

    Return UploadPhotoToServer(Image, Parameters_, "Story");

EndFunction

// Save image to album
// Saves an image to the community album
//
// Note:
// Methods in the API documentation: [photos.getUploadServer](@dev.vk.ru/ru/method/photos.getUploadServer), [photos.save](@dev.vk.ru/ru/method/photos.save)
//
// Parameters:
// AlbumID     - String, Number      - Album ID                                        - album
// Image       - BinaryData, String  - Image file                                      - picture
// Description - String              - Image description                               - description
// Parameters  - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function SaveImageToAlbum(Val AlbumID, Val Image, Val Description = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(AlbumID);
    OPI_TypeConversion.GetLine(Description);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Insert("album_id", AlbumID);
    Parameters_.Insert("caption" , Description);

    Return UploadPhotoToServer(Image, Parameters_, "Miscellaneous");

EndFunction

// Delete image
// Deletes an image from the album
//
// Note:
// Method at API documentation: [photos.delete](@dev.vk.ru/ru/method/photos.delete)
//
// Parameters:
// ImageID    - String, Number      - Image ID                                        - pictureid
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteImage(Val ImageID, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(ImageID);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("photo_id", ImageID);

    Return ExecuteAPIMethod("photos.delete", Parameters_);

EndFunction

// Upload video to server
// Uploads video to the group for further use
//
// Note:
// Method at API documentation: [video.save](@dev.vk.ru/ru/method/video.save)
//
// Parameters:
// Video       - String, BinaryData  - Video file                                      - file
// Name        - String              - Video name                                      - title
// Description - String              - Video description                               - description
// Album       - String              - Album ID, if necessary                          - album
// Parameters  - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - VK upload server response with video_id, video_hash, owner_id and other fields.
Function UploadVideoToServer(Val Video
    , Val Name
    , Val Description = ""
    , Val Album = ""
    , Val Parameters = "") Export

    String_     = "String";
    Parameters_ = GetStandardParameters(Parameters);

    OPI_Tools.AddField("name"       , Name        , String_, Parameters_);
    OPI_Tools.AddField("description", Description , String_, Parameters_);
    OPI_Tools.AddField("album_id"   , Album       , String_, Parameters_);

    Response = ExecuteAPIMethod("video.save", Parameters_);

    UploadURL = OPI_Tools.GetOr(Response, "response.upload_url", Undefined);

    If UploadURL = Undefined Then
        Return Response;
    EndIf;

    // !IRPSkip
    OPI_TypeConversion.GetBinaryData(Video);

    Files = New Map;
    Files.Insert("video_file|video.mp4", Video);

    Return OPI_HTTPRequests.PostMultipart(UploadURL, , Files, "video/mp4");

EndFunction

// Upload photo to server
// Uploads a photo to the server for further use and saves it with VK methods
//
// Parameters:
// Image      - String, BinaryData  - Image file                                               - file
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters          - auth
// View       - String              - Upload type: Post, Product, Story, Poll or Miscellaneous - type
//
// Returns:
// Map Of KeyAndValue - serialized JSON of the VK response. For the Post type it is an array of photos, for the Product type - photo_id, for the Story type - list of stories.
// If the upload server did not accept the file, its text response is returned
Function UploadPhotoToServer(Val Image, Val Parameters = "", Val View = "Post") Export

    UploadWay   = GetPhotoUploadWay(View);
    Parameters_ = GetStandardParameters(Parameters);

    OPI_TypeConversion.GetBinaryData(Image);

    ServerAddress = ExecuteAPIMethod(UploadWay.UploadURL, Parameters_);

    UploadURL = OPI_Tools.GetOr(ServerAddress, "response.upload_url", Undefined);

    If UploadURL = Undefined Then
        Return ServerAddress;
    EndIf;

    Files = New Map;
    Files.Insert(UploadWay.FileField + "|image.jpg", Image);

    SaveParameters = New Structure;
    Uploaded       = False;
    Response       = Undefined;

    For N = 0 To 4 Do

        OPI_Tools.Pause(N);

        // !IRPSkip
        // !IRPSkip
        Try

            If N > 0 Then

                ServerAddress = ExecuteAPIMethod(UploadWay.UploadURL, Parameters_);
                UploadURL     = OPI_Tools.GetOr(ServerAddress, "response.upload_url", UploadURL);

            EndIf;

            Response = OPI_HTTPRequests.PostMultipart(UploadURL, , Files);

        Except
            Response = ErrorDescription();
            Continue;
        EndTry;

        Response = OPI_AdvancedCall.NormalizeIntermediateResult(Response);

        If TypeOf(Response) <> Type("Map") Then
            Continue;
        EndIf;

        Uploaded = FillPhotoSavingParameters(UploadWay, Response, SaveParameters);

        If Uploaded Then
            Break;
        EndIf;

    EndDo;

    If Not Uploaded Then

        If TypeOf(Response) = Type("BinaryData") Then
            Response        = GetStringFromBinaryData(Response);
        EndIf;

        Return Response;

    EndIf;

    For Each Parameter In Parameters_ Do
        SaveParameters.Insert(Parameter.Key, Parameter.Value);
    EndDo;

    Return ExecuteAPIMethod(UploadWay.Save, SaveParameters);

EndFunction

#EndRegion

#Region InteractiveActions

// Make repost
// Reposts a post. If the wall ID is not passed, the post is searched on the group wall from the parameters
//
// Note:
// Method at API documentation: [wall.repost](@dev.vk.ru/ru/method/wall.repost)
//
// Parameters:
// PostID      - String, Number      - Post ID                                         - post
// WallID      - String, Number      - ID of the wall where the post is located        - from
// TargetWall  - String, Number      - ID of the target wall or group                  - to
// Advertising - Boolean             - Sign of an advertising post                     - ad
// Parameters  - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function MakeRepost(Val PostID
    , Val WallID = ""
    , Val TargetWall = ""
    , Val Advertising = False
    , Val Parameters = "") Export

    OPI_TypeConversion.GetLine(PostID);
    OPI_TypeConversion.GetLine(WallID);
    OPI_TypeConversion.GetLine(TargetWall);
    OPI_TypeConversion.GetBoolean(Advertising);

    Parameters_ = GetStandardParameters(Parameters);
    GroupID     = OPI_Tools.NumberToString(Parameters_["group_id"]);

    PostOwner = ?(ValueIsFilled(WallID), WallID, "-" + GroupID);
    Receiver  = ?(ValueIsFilled(TargetWall), TargetWall, GroupID);

    Parameters_.Insert("object"     , StrTemplate("wall%1_%2", PostOwner, PostID));
    Parameters_.Insert("group_id"   , StrReplace(Receiver    , "-"      , ""));
    Parameters_.Insert("mark_as_ads", ?(Advertising          , 1        , 0));

    Return ExecuteAPIMethod("wall.repost", Parameters_);

EndFunction

// Write a message
// Write a message to a user in the community's dialog
//
// Note:
// Method at API documentation: [messages.send](@dev.vk.ru/ru/method/messages.send)
//
// Parameters:
// Text           - String              - Message text                                                    - text
// UserID         - String              - Recipient user ID                                               - user
// Communitytoken - String              - Community chat bot token, which can be obtained in the settings - ct
// Keyboard       - String              - Keyboard JSON. See FormKeyboard                                 - keyboard
// Parameters     - Structure Of String - Authorization parameters. See GetAuthParameters                 - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function WriteMessage(Val Text
    , Val UserID
    , Val Communitytoken
    , Val Keyboard = ""
    , Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Text);
    OPI_TypeConversion.GetLine(UserID);
    OPI_TypeConversion.GetLine(Communitytoken);
    OPI_TypeConversion.GetCollection(Keyboard);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Insert("access_token", Communitytoken);
    Parameters_.Insert("user_id"     , UserID);
    Parameters_.Insert("peer_id"     , UserID);
    Parameters_.Insert("parse_mode"  , "Markdown");
    Parameters_.Insert("random_id"   , 0);
    Parameters_.Insert("message"     , Text);

    If ValueIsFilled(Keyboard) Then
        Parameters_.Insert("keyboard", Keyboard);
    EndIf;

    Return ExecuteAPIMethod("messages.send", Parameters_);

EndFunction

// Write a comment
// Creates a comment under the selected post on behalf of the community
//
// Note:
// Method at API documentation: [wall.createComment](@dev.vk.ru/ru/method/wall.createComment)
//
// Parameters:
// PostID     - String, Number      - ID of the target post                           - post
// WallID     - String, Number      - ID of the wall where the post is located        - wall
// Text       - String              - Comment text                                    - text
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function WriteComment(Val PostID, Val WallID, Val Text, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(PostID);
    OPI_TypeConversion.GetLine(WallID);
    OPI_TypeConversion.GetLine(Text);

    Parameters_ = GetStandardParameters(Parameters);
    GroupID     = OPI_Tools.NumberToString(Parameters_["group_id"]);

    Parameters_.Delete("group_id");
    Parameters_.Insert("owner_id"   , WallID);
    Parameters_.Insert("from_group" , GroupID);
    Parameters_.Insert("post_id"    , PostID);
    Parameters_.Insert("message"    , Text);

    Return ExecuteAPIMethod("wall.createComment", Parameters_);

EndFunction

// Shorten link
// Creates a shortened URL from a regular one
//
// Note:
// Method at API documentation: [utils.getShortLink](@dev.vk.ru/ru/method/utils.getShortLink)
//
// Parameters:
// URL        - String              - URL for shortening                              - url
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// String - Shortened URL. If VK did not return the link (for example, due to an error), its response is returned
Function ShortenLink(Val URL, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(URL);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("url", URL);

    Response = ExecuteAPIMethod("utils.getShortLink", Parameters_);

    ShortURL = OPI_Tools.GetOr(Response, "response.short_url", Undefined);

    If ShortURL = Undefined Then
        Return Response;
    EndIf;

    Return ShortURL;

EndFunction

#EndRegion

#Region Statistics

// Get statistics
// Gets application statistics for a period. stats.get accepts a single object, so community IDs are removed from the request
//
// Note:
// Method at API documentation: [stats.get](@dev.vk.ru/ru/method/stats.get)
//
// Parameters:
// StartDate  - Date                - Start date of the period                        - datefrom
// EndDate    - Date                - End date of the period                          - dateto
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function GetStatistics(Val StartDate, Val EndDate, Val Parameters = "") Export

    OPI_TypeConversion.GetDate(StartDate);
    OPI_TypeConversion.GetDate(EndDate);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Delete("group_id");
    Parameters_.Delete("from_group");
    Parameters_.Delete("owner_id");

    Parameters_.Insert("timestamp_from", OPI_Tools.UNIXTime(StartDate));
    Parameters_.Insert("timestamp_to"  , OPI_Tools.UNIXTime(EndDate));
    Parameters_.Insert("stats_groups"  , "visitors,reach,activity");

    Return ExecuteAPIMethod("stats.get", Parameters_);

EndFunction

// Get post statistics
// Gets statistics per post. Posts are requested in batches, no more than 30 per request
//
// Note:
// Method at API documentation: [stats.getPostReach](@dev.vk.ru/ru/method/stats.getPostReach)
//
// Parameters:
// PostIDsArray - Array of string, number - Array of post IDs                               - posts
// Parameters   - Structure Of String     - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Array of Map - post statistics data. If VK returned an error, its response is returned
Function GetPostStatistics(Val PostIDsArray, Val Parameters = "") Export

    OPI_TypeConversion.GetArray(PostIDsArray);

    Parameters_  = GetStandardParameters(Parameters);
    AnswersArray = New Array;
    MaximumPosts = 30;
    TotalPosts   = PostIDsArray.Count();
    Index        = 0;

    While Index < TotalPosts Do

        EndOfSet  = Min(Index + MaximumPosts, TotalPosts);
        SetsArray = New Array;

        For N = Index To EndOfSet - 1 Do
            SetsArray.Add(OPI_Tools.NumberToString(PostIDsArray[N]));
        EndDo;

        Parameters_.Insert("post_ids", StrConcat(SetsArray, ","));

        Response = ExecuteAPIMethod("stats.getPostReach", Parameters_);

        StatisticsArray = OPI_Tools.GetOr(Response, "response", Undefined);

        If TypeOf(StatisticsArray) <> Type("Array") Then
            Return Response;
        EndIf;

        For Each StatisticsItem In StatisticsArray Do
            AnswersArray.Add(StatisticsItem);
        EndDo;

        Index = EndOfSet;

    EndDo;

    Return AnswersArray;

EndFunction

#EndRegion

#Region AdAccountManagement

// Create advertising campaign
// Creates a campaign in the selected ad account two years ahead
//
// Note:
// Method at API documentation: [ads.createCampaigns](@dev.vk.ru/ru/method/ads.createCampaigns)
//
// Parameters:
// AccountID  - String, Number      - Advertising account ID                          - cabinet
// Name       - String              - Campaign name                                   - title
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateAdvertisingCampaign(Val AccountID, Val Name, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(AccountID);
    OPI_TypeConversion.GetLine(Name);

    StartDate = OPI_Tools.GetCurrentDate();
    EndDate   = AddMonth(StartDate, 24);

    Campaign = New Structure;
    Campaign.Insert("type"      , "promoted_posts");
    Campaign.Insert("name"      , Name);
    Campaign.Insert("day_limit" , 0);
    Campaign.Insert("all_limit" , 0);
    Campaign.Insert("start_time", OPI_Tools.UNIXTime(StartDate));
    Campaign.Insert("stop_time" , OPI_Tools.UNIXTime(EndDate));
    Campaign.Insert("status"    , 1);

    Data = New Array;
    Data.Add(Campaign);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("account_id" , AccountID);
    Parameters_.Insert("data"       , Data);

    Return ExecuteAPIMethod("ads.createCampaigns", Parameters_);

EndFunction

// Create advertising post
// Creates an advertising post based on a post
//
// Note:
// Method at API documentation: [ads.createAds](@dev.vk.ru/ru/method/ads.createAds)
//
// Parameters:
// CampaignNumber - String, Number      - Advertising campaign ID                         - campaign
// DailyLimit     - String, Number      - Daily limit in rubles                           - limit
// CategoryNumber - String, Number      - Advertising category number                     - category
// PostID         - String, Number      - ID of the post used for advertising             - post
// AccountID      - String, Number      - Advertising account ID                          - cabinet
// Parameters     - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateAd(Val CampaignNumber
    , Val DailyLimit
    , Val CategoryNumber
    , Val PostID
    , Val AccountID
    , Val Parameters = "") Export

    OPI_TypeConversion.GetLine(CampaignNumber);
    OPI_TypeConversion.GetLine(DailyLimit);
    OPI_TypeConversion.GetLine(CategoryNumber);
    OPI_TypeConversion.GetLine(PostID);
    OPI_TypeConversion.GetLine(AccountID);

    Parameters_ = GetStandardParameters(Parameters);
    GroupID     = OPI_Tools.NumberToString(Parameters_["group_id"]);

    Ad = New Structure;
    Ad.Insert("campaign_id"             , CampaignNumber);
    Ad.Insert("ad_format"               , 9);
    Ad.Insert("conversion_event_id"     , 1);
    Ad.Insert("autobidding"             , 1);
    Ad.Insert("cost_type"               , 3);
    Ad.Insert("goal_type"               , 2);
    Ad.Insert("ad_platform"             , "all");
    Ad.Insert("publisher_platforms"     , "vk");
    Ad.Insert("publisher_platforms_auto", "1");
    Ad.Insert("day_limit"               , DailyLimit);
    Ad.Insert("all_limit"               , "0");
    Ad.Insert("category1_id"            , CategoryNumber);
    Ad.Insert("age_restriction"         , 0);
    Ad.Insert("status"                  , 1);
    Ad.Insert("name"                    , "Ad");
    Ad.Insert("link_url"                , "https://vk.com/wall-" + GroupID + "_" + PostID);

    Data = New Array;
    Data.Add(Ad);

    Parameters_.Insert("data"       , Data);
    Parameters_.Insert("account_id" , AccountID);

    Return ExecuteAPIMethod("ads.createAds", Parameters_);

EndFunction

// Pause advertising post
// Pauses the display of the advertising post
//
// Note:
// Method at API documentation: [ads.updateAds](@dev.vk.ru/ru/method/ads.updateAds)
//
// Parameters:
// AccountID  - String, Number      - Advertising account ID                          - cabinet
// AdID       - String, Number      - Ad ID                                           - adv
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function PauseAdvertising(Val AccountID, Val AdID, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(AccountID);
    OPI_TypeConversion.GetLine(AdID);

    Ad = New Structure;
    Ad.Insert("ad_id" , AdID);
    Ad.Insert("status", 0);

    Data = New Array;
    Data.Add(Ad);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("account_id" , AccountID);
    Parameters_.Insert("data"       , Data);

    Return ExecuteAPIMethod("ads.updateAds", Parameters_);

EndFunction

// Get a list of advertising categories
// Gets a list of advertising category IDs for creating an advertising post
//
// Note:
// Method at API documentation: [ads.getCategories](@dev.vk.ru/ru/method/ads.getCategories)
//
// Parameters:
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function GetAdvertisingCategoryList(Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);

    Return ExecuteAPIMethod("ads.getCategories", Parameters_);

EndFunction

#EndRegion

#Region ProductManagement

// Get a list of product categories
// Gets the list of product category IDs to specify when creating a product. VK returns a category tree, the method collects it into a map
//
// Note:
// Method at API documentation: [market.getCategories](@dev.vk.ru/ru/method/market.getCategories)
//
// Parameters:
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of String - Key - Category ID, Value - Name. If VK returned an error, its response is returned
Function GetProductCategoryList(Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);

    Response = ExecuteAPIMethod("market.getCategories", Parameters_);

    Categories = OPI_Tools.GetOr(Response, "response.items", Undefined);

    If TypeOf(Categories) <> Type("Array") Then
        Return Response;
    EndIf;

    CategoryMap = New Map;
    AddProductCategories(Categories, CategoryMap);

    Return CategoryMap;

EndFunction

// Get product list
// Gets the community's product list
//
// Note:
// Method at API documentation: [market.get](@dev.vk.ru/ru/method/market.get)
//
// Parameters:
// Selection  - String, Number      - Selection ID, if filtering is needed            - sel
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Array of Map - community products. If VK returned an error, its response is returned
Function GetProductList(Val Selection = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Selection);

    Parameters_ = GetStandardParameters(Parameters);

    Parameters_.Insert("count"        , 200);
    Parameters_.Insert("extended"     , 1);
    Parameters_.Insert("with_disabled", 1);

    If ValueIsFilled(Selection) Then
        Parameters_.Insert("album_id", Selection);
    EndIf;

    Return GetListByPages("market.get", Parameters_, 200);

EndFunction

// Get products by ID
// Gets information about products by array of IDs
//
// Note:
// Method at API documentation: [market.getById](@dev.vk.ru/ru/method/market.getById)
//
// Parameters:
// Products   - String, Array of String - Array of product IDs                            - items
// Parameters - Structure Of String     - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function GetProductsByID(Val Products, Val Parameters = "") Export

    OPI_TypeConversion.GetArray(Products);

    Parameters_ = GetStandardParameters(Parameters);
    OwnerID     = OPI_Tools.NumberToString(Parameters_["owner_id"]);
    ProductsID  = New Array;

    For Each Product In Products Do
        ProductsID.Add(OwnerID + "_" + OPI_Tools.NumberToString(Product));
    EndDo;

    Parameters_.Insert("item_ids", StrConcat(ProductsID, ","));
    Parameters_.Insert("extended", 1);

    Return ExecuteAPIMethod("market.getById", Parameters_);

EndFunction

// Add product
// Adds a new product to the community's catalog
//
// Note:
// Methods in the API documentation: [market.add](@dev.vk.ru/ru/method/market.add), [market.addToAlbum](@dev.vk.ru/ru/method/market.addToAlbum)
//
// Parameters:
// ProductDescription - Map Of KeyAndValue  - Product description. See GetProductDescription  - product
// Selection          - String              - Selection ID for placing the product, if needed - sel
// Parameters         - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON of the VK response. If the product photo failed to upload, the upload server response is returned
Function AddProduct(Val ProductDescription, Val Selection = "", Val Parameters = "") Export

    Return ProductManagement(ProductDescription, , Selection, Parameters);

EndFunction

// Edit product
// Edits a previously created product
//
// Note:
// Method at API documentation: [market.edit](@dev.vk.ru/ru/method/market.edit)
//
// Parameters:
// Product            - Number, String      - Identifier of the product being edited          - item
// ProductDescription - Map Of KeyAndValue  - Product description. See GetProductDescription  - product
// Selection          - String              - Identifier of the new selection, if needed      - sel
// Parameters         - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function EditProduct(Val Product, Val ProductDescription, Val Selection = "", Val Parameters = "") Export

    Return ProductManagement(ProductDescription, Product, Selection, Parameters);

EndFunction

// Delete product
// Deletes a previously created product
//
// Note:
// Method at API documentation: [market.delete](@dev.vk.ru/ru/method/market.delete)
//
// Parameters:
// Product    - String, Number      - Product ID                                      - item
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteProduct(Val Product, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Product);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("item_id", Product);

    Return ExecuteAPIMethod("market.delete", Parameters_);

EndFunction

// Group products
// Groups products based on similar sets of properties
//
// Note:
// Method at API documentation: [market.groupItems](@dev.vk.ru/ru/method/market.groupItems)
//
// Parameters:
// ProductsArray - Array Of String     - Array of product IDs                            - items
// ExistingGroup - String              - ID of the existing group, if needed             - sellgroup
// Parameters    - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function GroupProducts(Val ProductsArray, Val ExistingGroup = "", Val Parameters = "") Export

    OPI_TypeConversion.GetLine(ExistingGroup);
    OPI_TypeConversion.GetArray(ProductsArray);

    ProductsID = New Array;

    For Each Product In ProductsArray Do
        ProductsID.Add(OPI_Tools.NumberToString(Product));
    EndDo;

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("item_ids", StrConcat(ProductsID, ","));

    If ValueIsFilled(ExistingGroup) Then
        Parameters_.Insert("item_group_id", ExistingGroup);
    EndIf;

    Return ExecuteAPIMethod("market.groupItems", Parameters_);

EndFunction

// Get product description
// Gets the description template for creating a product
//
// Parameters:
// Clear - Boolean - True > structure with empty values, False > values contain filling examples - empty
//
// Returns:
// Map Of KeyAndValue - Product description with the fields: Name, Description, Category (see GetProductCategoryList), Price,
// OldPrice, MainPhoto, URL, AdditionalPhotos, PropertyValues, MainInGroup, Width, Height, Depth, Weight, SKU, AvailableStock
Function GetProductDescription(Val Clear = False) Export

    Product = New Map;
    Product.Insert("Name"             , "New product");
    Product.Insert("Description"      , "Product description");
    Product.Insert("Category"         , "20173");
    Product.Insert("Price"            , 1);
    Product.Insert("OldPrice"         , Undefined);
    Product.Insert("MainPhoto"        , Undefined);
    Product.Insert("URL"              , Undefined);
    Product.Insert("AdditionalPhotos" , New Array);
    Product.Insert("PropertyValues"   , New Array);
    Product.Insert("MainInGroup"      , False);
    Product.Insert("Width"            , Undefined);
    Product.Insert("Height"           , Undefined);
    Product.Insert("Depth"            , Undefined);
    Product.Insert("Weight"           , Undefined);
    Product.Insert("SKU"              , Undefined);
    Product.Insert("AvailableBalance" , 1);

    If Clear Then
        For Each DescField In Product Do
            Product.Insert(DescField.Key, "");
        EndDo;
    EndIf;

    Return Product;

EndFunction

#EndRegion

#Region ProductSelectionManagement

// Get selection list
// Gets the list of product selections
//
// Note:
// Method at API documentation: [market.getAlbums](@dev.vk.ru/ru/method/market.getAlbums)
//
// Parameters:
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Array of Map - product selections. If VK returned an error, its response is returned
Function GetSelectionList(Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("count", 100);

    Return GetListByPages("market.getAlbums", Parameters_, 100);

EndFunction

// Get selections by ID
// Gets the list of selections by array of IDs
//
// Note:
// Method at API documentation: [market.getAlbumById](@dev.vk.ru/ru/method/market.getAlbumById)
//
// Parameters:
// Selections - String, Array of String - Selection IDs                                   - sels
// Parameters - Structure Of String     - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function GetSelectionsByID(Val Selections, Val Parameters = "") Export

    OPI_TypeConversion.GetArray(Selections);

    SelectionsID = New Array;

    For Each Selection In Selections Do
        SelectionsID.Add(OPI_Tools.NumberToString(Selection));
    EndDo;

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("album_ids", StrConcat(SelectionsID, ","));

    Return ExecuteAPIMethod("market.getAlbumById", Parameters_);

EndFunction

// Create product selection
// Creates an empty product selection
//
// Note:
// Method at API documentation: [market.addAlbum](@dev.vk.ru/ru/method/market.addAlbum)
//
// Parameters:
// Name       - String              - Selection name                                  - title
// Image      - String, BinaryData  - Image file                                      - picture
// Main       - Boolean             - Main                                            - main
// Hidden     - Boolean             - Hidden                                          - hidden
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateProductCollection(Val Name
    , Val Image
    , Val Main = False
    , Val Hidden = False
    , Val Parameters = "") Export

    Return SelectionManagement(Name, Image, , Main, Hidden, Parameters);

EndFunction

// Edit product selection
// Edits the properties of a product selection
//
// Note:
// Method at API documentation: [market.editAlbum](@dev.vk.ru/ru/method/market.editAlbum)
//
// Parameters:
// Name       - String              - New selection name                              - title
// Selection  - String              - Selection ID                                    - sel
// Image      - String, BinaryData  - New selection image                             - picture
// Main       - Boolean             - Main                                            - main
// Hidden     - Boolean             - Hidden                                          - hidden
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function EditProductCollection(Val Name
    , Val Selection
    , Val Image = ""
    , Val Main = False
    , Val Hidden = False
    , Val Parameters = "") Export

    Return SelectionManagement(Name, Image, Selection, Main, Hidden, Parameters);

EndFunction

// Add product to selection
// Adds a product to the selection
//
// Note:
// Method at API documentation: [market.addToAlbum](@dev.vk.ru/ru/method/market.addToAlbum)
//
// Parameters:
// ProductsArray - Array of string, number - Array of products or product                    - items
// Selection     - String                  - Selection ID                                    - sel
// Parameters    - Structure Of String     - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function AddProductToCollection(Val ProductsArray, Val Selection, Val Parameters = "") Export

    OPI_TypeConversion.GetArray(ProductsArray);
    OPI_TypeConversion.GetLine(Selection);

    ProductsID = New Array;

    For Each Product In ProductsArray Do
        ProductsID.Add(OPI_Tools.NumberToString(Product));
    EndDo;

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("item_ids" , StrConcat(ProductsID, ","));
    Parameters_.Insert("album_ids", Selection);

    Return ExecuteAPIMethod("market.addToAlbum", Parameters_);

EndFunction

// Remove product from selection
// Removes a previously added product from the selection
//
// Note:
// Method at API documentation: [market.removeFromAlbum](@dev.vk.ru/ru/method/market.removeFromAlbum)
//
// Parameters:
// Product    - String              - Product ID                                      - item
// Selection  - String              - Selection ID                                    - sel
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function RemoveProductFromSelection(Val Product, Val Selection, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Product);
    OPI_TypeConversion.GetLine(Selection);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("item_id"  , Product);
    Parameters_.Insert("album_ids", Selection);

    Return ExecuteAPIMethod("market.removeFromAlbum", Parameters_);

EndFunction

// Delete selection
// Deletes the selection by ID
//
// Note:
// Method at API documentation: [market.deleteAlbum](@dev.vk.ru/ru/method/market.deleteAlbum)
//
// Parameters:
// Selection  - String              - Selection ID                                    - sel
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteSelection(Val Selection, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Selection);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("album_id", Selection);

    Return ExecuteAPIMethod("market.deleteAlbum", Parameters_);

EndFunction

#EndRegion

#Region ProductPropertiesManagement

// Get property list
// Gets the list of properties of group products
//
// Note:
// Method at API documentation: [market.getProperties](@dev.vk.ru/ru/method/market.getProperties)
//
// Parameters:
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Array of Map - product properties. If VK returned an error, its response is returned
Function GetPropertyList(Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);

    Response = ExecuteAPIMethod("market.getProperties", Parameters_);

    Properties = OPI_Tools.GetOr(Response, "response.items", Undefined);

    If TypeOf(Properties) <> Type("Array") Then
        Return Response;
    EndIf;

    Return Properties;

EndFunction

// Create product property
// Creates a new property for use in products
//
// Note:
// Method at API documentation: [market.addProperty](@dev.vk.ru/ru/method/market.addProperty)
//
// Parameters:
// Name       - String              - Property name                                   - title
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function CreateProductProperty(Val Name, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Name);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("title", Name);

    Return ExecuteAPIMethod("market.addProperty", Parameters_);

EndFunction

// Edit product property
// Edits the existing product property
//
// Note:
// Method at API documentation: [market.editProperty](@dev.vk.ru/ru/method/market.editProperty)
//
// Parameters:
// Name       - String              - New name                                        - title
// Property   - String, Number      - Property ID                                     - prop
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function EditProductProperty(Val Name, Val Property, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Name);
    OPI_TypeConversion.GetLine(Property);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("title"      , Name);
    Parameters_.Insert("property_id", Property);
    Parameters_.Insert("type"       , "text");

    Return ExecuteAPIMethod("market.editProperty", Parameters_);

EndFunction

// Delete product property
// Deletes the existing product property
//
// Note:
// Method at API documentation: [market.deleteProperty](@dev.vk.ru/ru/method/market.deleteProperty)
//
// Parameters:
// Property   - String, Number      - Property ID                                     - prop
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteProductProperty(Val Property, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Property);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("property_id", Property);

    Return ExecuteAPIMethod("market.deleteProperty", Parameters_);

EndFunction

// Add product property variant
// Adds a variant for an existing property
//
// Note:
// Method at API documentation: [market.addPropertyVariant](@dev.vk.ru/ru/method/market.addPropertyVariant)
//
// Parameters:
// Value      - String              - Property value                                  - value
// Property   - String, Number      - Property ID where the variant is added          - prop
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function AddProductPropertyVariant(Val Value, Val Property, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Property);
    OPI_TypeConversion.GetLine(Value);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("property_id", Property);
    Parameters_.Insert("title"      , Value);

    Return ExecuteAPIMethod("market.addPropertyVariant", Parameters_);

EndFunction

// Edit product property variant
// Edits the value of an existing product property variant
//
// Note:
// Method at API documentation: [market.editPropertyVariant](@dev.vk.ru/ru/method/market.editPropertyVariant)
//
// Parameters:
// Value      - String              - New property value                              - value
// Property   - String, Number      - Property ID                                     - prop
// Option     - String, Number      - Variant ID                                      - option
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function EditProductPropertyVariant(Val Value, Val Property, Val Option, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Value);
    OPI_TypeConversion.GetLine(Property);
    OPI_TypeConversion.GetLine(Option);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("property_id", Property);
    Parameters_.Insert("variant_id" , Option);
    Parameters_.Insert("title"      , Value);

    Return ExecuteAPIMethod("market.editPropertyVariant", Parameters_);

EndFunction

// Delete product property variant
// Deletes the previously created product property variant
//
// Note:
// Method at API documentation: [market.deletePropertyVariant](@dev.vk.ru/ru/method/market.deletePropertyVariant)
//
// Parameters:
// Option     - String, Number      - Variant ID                                      - option
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function DeleteProductPropertyVariant(Val Option, Val Parameters = "") Export

    OPI_TypeConversion.GetLine(Option);

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("variant_id", Option);

    Return ExecuteAPIMethod("market.deletePropertyVariant", Parameters_);

EndFunction

#EndRegion

#Region OrderManagement

// Get order list
// Returns the community's order list
//
// Note:
// Method at API documentation: [market.getGroupOrders](@dev.vk.ru/ru/method/market.getGroupOrders)
//
// Parameters:
// Parameters - Structure Of String - Authorization parameters. See GetAuthParameters - auth
//
// Returns:
// Array of Map - community orders. If VK returned an error, its response is returned
Function GetOrderList(Val Parameters = "") Export

    Parameters_ = GetStandardParameters(Parameters);
    Parameters_.Insert("count", 50);

    Return GetListByPages("market.getGroupOrders", Parameters_, 50);

EndFunction

#EndRegion

#Region Others

// Create keyboard
// Forms a keyboard from an array of buttons
//
// Parameters:
// ButtonArray - Array of String - Array of button titles - buttons
//
// Returns:
// String - Keyboard JSON
Function FormKeyboard(Val ButtonArray) Export

    OPI_TypeConversion.GetArray(ButtonArray);

    Keyboard      = New Structure;
    KeyboardArray = New Array;
    ArrayBlock    = New Array;

    For Each Action In ButtonArray Do

        Button     = New Structure;
        Expression = New Structure;

        Expression.Insert("type" , "text");
        Expression.Insert("label", Action);

        Button.Insert("action", Expression);
        ArrayBlock.Add(Button);

    EndDo;

    KeyboardArray.Add(ArrayBlock);

    Keyboard.Insert("buttons" , KeyboardArray);
    Keyboard.Insert("one_time", False);

    Return OPI_Tools.JSONString(Keyboard, , False);

EndFunction

#EndRegion

#EndRegion

#Region Private

// API version
// Returns the VK API version that is used in all requests and in the token retrieval link
//
// Returns:
// String - VK API version
Function APIVersion()

    Return "5.199";

EndFunction

// Execute API method
// Sends a request to the VK method and returns the parsed response JSON, including a response with a VK error
//
// Parameters:
// MethodName - String - VK method name, for example wall.post
// Parameters - Structure - Request parameters. See GetStandardParameters
//
// Returns:
// Map Of KeyAndValue - serialized JSON response from VK
Function ExecuteAPIMethod(Val MethodName, Val Parameters)

    Response = OPI_HTTPRequests.Get("api.vk.ru/method/" + MethodName, Parameters);

    Return OPI_AdvancedCall.NormalizeIntermediateResult(Response);

EndFunction

// Get default request parameters
// Returns a new structure with the VK request parameters. Keys of the passed structure overwrite the default values,
// the passed structure itself does not change
//
// Parameters:
// Parameters - Structure, Map, String - Parameters obtained from GetAuthParameters, JSON or file path
//
// Returns:
// Structure - access_token - token that can be obtained in the browser via the link from CreateTokenRetrievalLink;
// from_group - actions are performed on behalf of the group; owner_id - Group ID with "-" at the beginning;
// v - API version; app_id - ID of the application created in the developer console; group_id - owner_id without "-";
// as well as all passed keys
Function GetStandardParameters(Val Parameters = "")

    Parameters_ = New Structure;

    Parameters_.Insert("access_token", "");
    Parameters_.Insert("from_group"  , "1");
    Parameters_.Insert("owner_id"    , "");
    Parameters_.Insert("v"           , APIVersion());
    Parameters_.Insert("app_id"      , "");
    Parameters_.Insert("group_id"    , "");

    OPI_TypeConversion.GetCollection(Parameters);

    If TypeOf(Parameters) = Type("Structure") Or TypeOf(Parameters) = Type("Map") Then
        For Each PassedParameter In Parameters Do
            Parameters_.Insert(PassedParameter.Key, OPI_Tools.NumberToString(PassedParameter.Value));
        EndDo;
    EndIf;

    Return Parameters_;

EndFunction

// Get list by pages
// Calls the VK method with an offset until all objects from response.items are received
//
// Parameters:
// MethodName - String - VK method name
// Parameters - Structure - Request parameters. The offset is added to this structure
// MaxCount - Number - How many objects a single request returns (the count parameter)
//
// Returns:
// Array - All objects from response.items. If VK returned an error, its response is returned
Function GetListByPages(Val MethodName, Parameters, Val MaxCount)

    List   = New Array;
    Offset = 0;

    While True Do

        Parameters.Insert("offset", Offset);

        Response = ExecuteAPIMethod(MethodName, Parameters);

        Items = OPI_Tools.GetOr(Response, "response.items", Undefined);

        If TypeOf(Items) <> Type("Array") Then
            Return Response;
        EndIf;

        For Each Element In Items Do
            List.Add(Element);
        EndDo;

        If Items.Count() < MaxCount Then
            Break;
        EndIf;

        Offset = Offset + MaxCount;

    EndDo;

    Return List;

EndFunction

// Get photo upload way
// Determines the VK methods, the file field in multipart and the saving method by the upload type
//
// Parameters:
// View - String - Post, Product, Story, Poll or Miscellaneous
//
// Returns:
// Structure - UploadAddress, Saving, FileField, PhotoField, Way
Function GetPhotoUploadWay(Val View)

    If View = "Post" Then

        UploadMethod = "photos.getWallUploadServer";
        SaveMethod   = "photos.saveWallPhoto";
        FileField    = "photo";
        PhotoField   = "photo";
        Way          = "ResponseFields";

    ElsIf View = "Product" Then

        UploadMethod = "market.getProductPhotoUploadServer";
        SaveMethod   = "market.saveProductPhoto";
        FileField    = "file";
        PhotoField   = "";
        Way          = "FullResponse";

    ElsIf View = "Story" Then

        UploadMethod = "stories.getPhotoUploadServer";
        SaveMethod   = "stories.save";
        FileField    = "file";
        PhotoField   = "";
        Way          = "UploadResult";

    ElsIf View = "Poll" Then

        UploadMethod = "polls.getPhotoUploadServer";
        SaveMethod   = "polls.savePhoto";
        FileField    = "file";
        PhotoField   = "photo";
        Way          = "ResponseFields";

    ElsIf View = "Miscellaneous" Then

        UploadMethod = "photos.getUploadServer";
        SaveMethod   = "photos.save";
        FileField    = "file1";
        PhotoField   = "photos_list";
        Way          = "ResponseFields";

    Else

        Raise StrTemplate("Unknown photo upload type: %1. Allowed values: Post, Product, Story, Poll, Miscellaneous", View);

    EndIf;

    UploadWay = New Structure;

    UploadWay.Insert("UploadURL"  , UploadMethod);
    UploadWay.Insert("Save"       , SaveMethod);
    UploadWay.Insert("FileField"  , FileField);
    UploadWay.Insert("PhotoField" , PhotoField);
    UploadWay.Insert("Way"        , Way);

    Return UploadWay;

EndFunction

// Fills photo saving parameters
// Transfers the upload server response to the photo saving method parameters
//
// Parameters:
// UploadWay - Structure - See GetPhotoUploadWay
// Response - Map - Upload server response
// SaveParameters - Structure - Save method parameters to which the fields are added
//
// Returns:
// Boolean - True if the response contains all the data for saving
Function FillPhotoSavingParameters(Val UploadWay, Val Response, SaveParameters)

    Way = UploadWay.Way;

    If Way = "ResponseFields" Then

        PhotoField = UploadWay.PhotoField;

        If Not ValueIsFilled(Response["hash"]) Or Not ValueIsFilled(Response[PhotoField]) Then
            Return False;
        EndIf;

        SaveParameters.Insert("hash"     , Response["hash"]);
        SaveParameters.Insert(PhotoField , Response[PhotoField]);

        Host = Response["server"];

        If ValueIsFilled(Host) Then
            SaveParameters.Insert("server", OPI_Tools.NumberToString(Host));
        EndIf;

        Album = Response["aid"];

        If ValueIsFilled(Album) Then
            SaveParameters.Insert("aid", OPI_Tools.NumberToString(Album));
        EndIf;

    ElsIf Way = "FullResponse" Then

        If Not ValueIsFilled(Response["album_id"]) Or Not ValueIsFilled(Response["meta"]) Then
            Return False;
        EndIf;

        SaveParameters.Insert("upload_response", OPI_Tools.JSONString(Response, , False));

    Else

        UploadResult = OPI_Tools.GetOr(Response, "response.upload_result", Undefined);

        If UploadResult = Undefined Then
            Return False;
        EndIf;

        SaveParameters.Insert("upload_results", UploadResult);

    EndIf;

    Return True;

EndFunction

// Get image ID
// Uploads a photo and returns the ID of the saved photo
//
// Parameters:
// Image - String, BinaryData - Image file
// Parameters - Structure - Request parameters
// View - String - Upload type. See UploadPhotoToServer
//
// Returns:
// String - Photo ID. If the photo failed to upload, the VK or upload server response is returned
Function GetImageID(Val Image, Val Parameters, Val View)

    Response = UploadPhotoToServer(Image, Parameters, View);

    PhotoID = OPI_Tools.GetOr(Response, "response.photo_id", Undefined);

    If PhotoID = Undefined Then
        Return Response;
    EndIf;

    Return OPI_Tools.NumberToString(PhotoID);

EndFunction

// Get image map
// Uploads a photo to the wall and returns the first photo from the response
//
// Parameters:
// Image - String, BinaryData - Image file
// Parameters - Structure - Request parameters
// View - String - Upload type. See UploadPhotoToServer
//
// Returns:
// Map Of KeyAndValue - Photo with the id, owner_id and other fields. If the photo failed to upload, the VK or upload server response is returned
Function GetImageMap(Val Image, Val Parameters, Val View)

    Response = UploadPhotoToServer(Image, Parameters, View);

    Photos = OPI_Tools.GetOr(Response, "response", Undefined);

    If TypeOf(Photos) <> Type("Array") Or Photos.Count() = 0 Then
        Return Response;
    EndIf;

    Return Photos[0];

EndFunction

// Get product parameters map
// Returns a map of the Russian product description field names to the parameters of the market.add and market.edit methods
//
// Returns:
// Map Of String - Key - product description field, Value - VK method parameter
Function GetProductParameterMapping()

    Fields = New Map;
    Fields.Insert("Name"            , "name");
    Fields.Insert("Description"     , "description");
    Fields.Insert("Category"        , "category_id");
    Fields.Insert("Price"           , "price");
    Fields.Insert("OldPrice"        , "old_price");
    Fields.Insert("URL"             , "url");
    Fields.Insert("MainInGroup"     , "is_main_variant");
    Fields.Insert("Width"           , "dimension_width");
    Fields.Insert("Height"          , "dimension_height");
    Fields.Insert("Depth"           , "dimension_length");
    Fields.Insert("Weight"          , "weight");
    Fields.Insert("SKU"             , "sku");
    Fields.Insert("AvailableBalance", "stock_amount");

    Return Fields;

EndFunction

// Fills product request parameters
// Uploads the product photo and transfers the product description fields to the method parameters
//
// Parameters:
// ProductDescription - Map, Structure - Product description. See GetProductDescription
// Parameters - Structure - Request parameters to which the fields are added
//
// Returns:
// Undefined - Photos are uploaded, the request can be sent. Otherwise, the VK or upload server error response is returned
Function FillProductRequestFields(Val ProductDescription, Parameters)

    MainPhoto = OPI_Tools.GetOr(ProductDescription, "MainPhoto", Undefined);

    If ValueIsFilled(MainPhoto) Then

        // !IRPSkip
        // !IRPSkip
        // !IRPSkip
        PhotoID = GetImageID(MainPhoto, Parameters, "Product");

        If TypeOf(PhotoID) <> Type("String") Then
            Return PhotoID;
        EndIf;

        Parameters.Insert("main_photo_id", PhotoID);

    EndIf;

    AdditionalPhotos = OPI_Tools.GetOr(ProductDescription, "AdditionalPhotos", Undefined);

    If TypeOf(AdditionalPhotos) = Type("Array") And AdditionalPhotos.Count() > 0 Then

        PhotosID = New Array;

        For Each Photo In AdditionalPhotos Do

            // !IRPSkip
            // !IRPSkip
            // !IRPSkip
            PhotoID = GetImageID(Photo, Parameters, "Product");

            If TypeOf(PhotoID) <> Type("String") Then
                Return PhotoID;
            EndIf;

            PhotosID.Add(PhotoID);

        EndDo;

        Parameters.Insert("photo_ids", StrConcat(PhotosID, ","));

    EndIf;

    PropertyValues = OPI_Tools.GetOr(ProductDescription, "PropertyValues", Undefined);

    If ValueIsFilled(PropertyValues) Then
        Parameters.Insert("variant_ids", OPI_Tools.NumberToString(PropertyValues));
    EndIf;

    For Each Field In GetProductParameterMapping() Do

        Value = OPI_Tools.GetOr(ProductDescription, Field.Key, Undefined);

        If Value <> Undefined Then
            Parameters.Insert(Field.Value, Value);
        EndIf;

    EndDo;

    Return Undefined;

EndFunction

// Adds product categories
// Traverses the category tree and adds each category to the "ID map - name"
//
// Parameters:
// Categories - Array - Items response.items, children or subcategories
// CategoryMap - Map - Map to fill
Procedure AddProductCategories(Val Categories, CategoryMap)

    For Each Category In Categories Do

        CategoryID = OPI_Tools.GetOr(Category, "id", Undefined);
        Name       = OPI_Tools.GetOr(Category, "name", Undefined);

        If CategoryID <> Undefined And Name <> Undefined Then
            CategoryMap.Insert(CategoryID, Name);
        EndIf;

        NestedCategories = OPI_Tools.GetOr(Category, "children", Undefined);

        If TypeOf(NestedCategories) <> Type("Array") Then
            NestedCategories = OPI_Tools.GetOr(Category, "subcategories", Undefined);
        EndIf;

        If TypeOf(NestedCategories) = Type("Array") Then
            AddProductCategories(NestedCategories, CategoryMap);
        EndIf;

    EndDo;

EndProcedure

Function ProductManagement(Val ProductDescription, Val ProductID = "", Val Selection = "", Val Parameters = "")

    OPI_TypeConversion.GetLine(ProductID);
    OPI_TypeConversion.GetLine(Selection);
    OPI_TypeConversion.GetCollection(ProductDescription);

    Parameters_ = GetStandardParameters(Parameters);

    // !IRPSkip
    // !IRPSkip
    // !IRPSkip
    // !IRPSkip
    Error = FillProductRequestFields(ProductDescription, Parameters_);

    If Error <> Undefined Then
        Return Error;
    EndIf;

    If ValueIsFilled(ProductID) Then
        Parameters_.Insert("item_id", ProductID);
        Method = "market.edit";
    Else
        Method = "market.add";
    EndIf;

    Response = ExecuteAPIMethod(Method, Parameters_);

    If ValueIsFilled(ProductID) Or Not ValueIsFilled(Selection) Then
        Return Response;
    EndIf;

    CreatedProductID = OPI_Tools.GetOr(Response, "response.market_item_id", Undefined);

    If CreatedProductID = Undefined Then
        Return Response;
    EndIf;

    AddProductToCollection(CreatedProductID, Selection, Parameters);

    Return Response;

EndFunction

Function SelectionManagement(Val Name
    , Val Image       = ""
    , Val SelectionID = ""
    , Val Main        = False
    , Val Hidden      = False
    , Val Parameters  = "")

    OPI_TypeConversion.GetLine(Name);
    OPI_TypeConversion.GetLine(SelectionID);
    OPI_TypeConversion.GetBoolean(Main);
    OPI_TypeConversion.GetBoolean(Hidden);

    Parameters_ = GetStandardParameters(Parameters);

    // !IRPSkip
    // !IRPSkip
    Error = AddImageParameter(Image, SelectionID, Parameters_);

    If Error <> "" Then
        Return Error;
    EndIf;

    Parameters_.Insert("title"     , Name);
    Parameters_.Insert("main_album", ?(Main   , 1, 0));
    Parameters_.Insert("is_hidden" , ?(Hidden , 1, 0));

    If ValueIsFilled(SelectionID) Then
        Parameters_.Insert("album_id", SelectionID);
        Method = "market.editAlbum";
    Else
        Method = "market.addAlbum";
    EndIf;

    Return ExecuteAPIMethod(Method, Parameters_);

EndFunction

// Adds a selection image parameter
// Uploads a new selection image or takes the image of the existing selection and adds photo_id to the parameters
//
// Parameters:
// Image - String, BinaryData - New selection image. If empty, the image is taken from the existing selection
// SelectionID - String - Existing selection ID
// Parameters - Structure - Request parameters to which photo_id is added
//
// Returns:
// String - Empty string if photo_id is added or not needed. Otherwise, the VK or upload server error response is returned
Function AddImageParameter(Val Image, Val SelectionID, Parameters)

    If ValueIsFilled(Image) Then

        // !IRPSkip
        // !IRPSkip
        // !IRPSkip
        PhotoID = GetImageID(Image, Parameters, "Product");

        If TypeOf(PhotoID) <> Type("String") Then
            Return PhotoID;
        EndIf;

        Parameters.Insert("photo_id", PhotoID);

    ElsIf ValueIsFilled(SelectionID) Then

        // !IRPSkip
        Selections = GetSelectionArray(SelectionID, Parameters);

        If TypeOf(Selections) <> Type("Array") Then
            Return Selections;
        EndIf;

        If Selections.Count() > 0 Then

            PhotoID = OPI_Tools.GetOr(Selections[0], "photo.id", Undefined);

            If PhotoID <> Undefined Then
                Parameters.Insert("photo_id", OPI_Tools.NumberToString(PhotoID));
            EndIf;

        EndIf;

    EndIf;

    Return "";

EndFunction

// Get array of selections
// Returns an array of selections from the market.getAlbumById response
//
// Parameters:
// Selections - String, Array - Selection IDs
// Parameters - Structure - Request parameters
//
// Returns:
// Array of Map - selections. If VK returned an error, its response is returned
Function GetSelectionArray(Val Selections, Val Parameters = "")

    Response = GetSelectionsByID(Selections, Parameters);

    SelectionArray = OPI_Tools.GetOr(Response, "response.items", Undefined);

    If TypeOf(SelectionArray) <> Type("Array") Then
        Return Response;
    EndIf;

    Return SelectionArray;

EndFunction

#EndRegion


#Region Alternate

Function СоздатьСсылкуПолученияТокена(Val App_id) Export
    Return CreateTokenRetrievalLink(App_id);
EndFunction

Function ПолучитьПараметрыАвторизации(Val IDГруппы, Val IDПриложения, Val ТокенАвторизации) Export
    Return GetAuthParameters(IDГруппы, IDПриложения, ТокенАвторизации);
EndFunction

Function СоздатьПост(Val Текст, Val МассивКартинок, Val Реклама = False, Val СсылкаПодЗаписью = "", Val Параметры = "") Export
    Return CreatePost(Текст, МассивКартинок, Реклама, СсылкаПодЗаписью, Параметры);
EndFunction

Function СоздатьСоставнойПост(Val Текст, Val Объекты, Val Реклама = False, Val СсылкаПодЗаписью = "", Val Параметры = "") Export
    Return CreateCompositePost(Текст, Объекты, Реклама, СсылкаПодЗаписью, Параметры);
EndFunction

Function УдалитьПост(Val IDПоста, Val Параметры = "") Export
    Return DeletePost(IDПоста, Параметры);
EndFunction

Function СоздатьОпрос(Val Вопрос, Val МассивОтветов, Val Картинка = "", Val Текст = "", Val Параметры = "") Export
    Return CreatePoll(Вопрос, МассивОтветов, Картинка, Текст, Параметры);
EndFunction

Function СоздатьАльбом(Val Наименование, Val Описание = "", Val Параметры = "") Export
    Return CreateAlbum(Наименование, Описание, Параметры);
EndFunction

Function УдалитьАльбом(Val IDАльбома, Val Параметры = "") Export
    Return DeleteAlbum(IDАльбома, Параметры);
EndFunction

Function СоздатьИсторию(Val Картинка, Val URL = "", Val Параметры = "") Export
    Return CreateStory(Картинка, URL, Параметры);
EndFunction

Function СохранитьКартинкуВАльбом(Val IDАльбома, Val Картинка, Val Описание = "", Val Параметры = "") Export
    Return SaveImageToAlbum(IDАльбома, Картинка, Описание, Параметры);
EndFunction

Function УдалитьКартинку(Val IDКартинки, Val Параметры = "") Export
    Return DeleteImage(IDКартинки, Параметры);
EndFunction

Function ЗагрузитьВидеоНаСервер(Val Видео, Val Наименование, Val Описание = "", Val Альбом = "", Val Параметры = "") Export
    Return UploadVideoToServer(Видео, Наименование, Описание, Альбом, Параметры);
EndFunction

Function ЗагрузитьФотоНаСервер(Val Картинка, Val Параметры = "", Val Вид = "Пост") Export
    Return UploadPhotoToServer(Картинка, Параметры, Вид);
EndFunction

Function СделатьРепост(Val IDПоста, Val IDСтены = "", Val ЦелеваяСтена = "", Val Рекламный = False, Val Параметры = "") Export
    Return MakeRepost(IDПоста, IDСтены, ЦелеваяСтена, Рекламный, Параметры);
EndFunction

Function НаписатьСообщение(Val Текст, Val IDПользователя, Val Communitytoken, Val Клавиатура = "", Val Параметры = "") Export
    Return WriteMessage(Текст, IDПользователя, Communitytoken, Клавиатура, Параметры);
EndFunction

Function НаписатьКомментарий(Val IDПоста, Val IDСтены, Val Текст, Val Параметры = "") Export
    Return WriteComment(IDПоста, IDСтены, Текст, Параметры);
EndFunction

Function СократитьСсылку(Val URL, Val Параметры = "") Export
    Return ShortenLink(URL, Параметры);
EndFunction

Function ПолучитьСтатистику(Val ДатаНачала, Val ДатаОкончания, Val Параметры = "") Export
    Return GetStatistics(ДатаНачала, ДатаОкончания, Параметры);
EndFunction

Function ПолучитьСтатистикуПостов(Val МассивИДПостов, Val Параметры = "") Export
    Return GetPostStatistics(МассивИДПостов, Параметры);
EndFunction

Function СоздатьРекламнуюКампанию(Val IDКабинета, Val Наименование, Val Параметры = "") Export
    Return CreateAdvertisingCampaign(IDКабинета, Наименование, Параметры);
EndFunction

Function СоздатьРекламноеОбъявление(Val НомерКампании, Val ДневнойЛимит, Val НомерКатегории, Val IDПоста, Val IDКабинета, Val Параметры = "") Export
    Return CreateAd(НомерКампании, ДневнойЛимит, НомерКатегории, IDПоста, IDКабинета, Параметры);
EndFunction

Function ПриостановитьРекламноеОбъявление(Val IDКабинета, Val IDОбъявления, Val Параметры = "") Export
    Return PauseAdvertising(IDКабинета, IDОбъявления, Параметры);
EndFunction

Function ПолучитьСписокРекламныхКатегорий(Val Параметры = "") Export
    Return GetAdvertisingCategoryList(Параметры);
EndFunction

Function ПолучитьСписокКатегорийТоваров(Val Параметры = "") Export
    Return GetProductCategoryList(Параметры);
EndFunction

Function ПолучитьСписокТоваров(Val Подборка = "", Val Параметры = "") Export
    Return GetProductList(Подборка, Параметры);
EndFunction

Function ПолучитьТоварыПоИД(Val Товары, Val Параметры = "") Export
    Return GetProductsByID(Товары, Параметры);
EndFunction

Function ДобавитьТовар(Val ОписаниеТовара, Val Подборка = "", Val Параметры = "") Export
    Return AddProduct(ОписаниеТовара, Подборка, Параметры);
EndFunction

Function ИзменитьТовар(Val Товар, Val ОписаниеТовара, Val Подборка = "", Val Параметры = "") Export
    Return EditProduct(Товар, ОписаниеТовара, Подборка, Параметры);
EndFunction

Function УдалитьТовар(Val Товар, Val Параметры = "") Export
    Return DeleteProduct(Товар, Параметры);
EndFunction

Function СгруппироватьТовары(Val МассивТоваров, Val СуществующаяГруппа = "", Val Параметры = "") Export
    Return GroupProducts(МассивТоваров, СуществующаяГруппа, Параметры);
EndFunction

Function ПолучитьОписаниеТовара(Val Пустая = False) Export
    Return GetProductDescription(Пустая);
EndFunction

Function ПолучитьСписокПодборок(Val Параметры = "") Export
    Return GetSelectionList(Параметры);
EndFunction

Function ПолучитьПодборкиПоИД(Val Подборки, Val Параметры = "") Export
    Return GetSelectionsByID(Подборки, Параметры);
EndFunction

Function СоздатьПодборкуТоваров(Val Название, Val Картинка, Val Основная = False, Val Скрытая = False, Val Параметры = "") Export
    Return CreateProductCollection(Название, Картинка, Основная, Скрытая, Параметры);
EndFunction

Function ИзменитьПодборкуТоваров(Val Название, Val Подборка, Val Картинка = "", Val Основная = False, Val Скрытая = False, Val Параметры = "") Export
    Return EditProductCollection(Название, Подборка, Картинка, Основная, Скрытая, Параметры);
EndFunction

Function ДобавитьТоварВПодборку(Val МассивТоваров, Val Подборка, Val Параметры = "") Export
    Return AddProductToCollection(МассивТоваров, Подборка, Параметры);
EndFunction

Function УдалитьТоварИзПодборки(Val Товар, Val Подборка, Val Параметры = "") Export
    Return RemoveProductFromSelection(Товар, Подборка, Параметры);
EndFunction

Function УдалитьПодборку(Val Подборка, Val Параметры = "") Export
    Return DeleteSelection(Подборка, Параметры);
EndFunction

Function ПолучитьСписокСвойств(Val Параметры = "") Export
    Return GetPropertyList(Параметры);
EndFunction

Function СоздатьСвойствоТовара(Val Название, Val Параметры = "") Export
    Return CreateProductProperty(Название, Параметры);
EndFunction

Function ИзменитьСвойствоТовара(Val Название, Val Свойство, Val Параметры = "") Export
    Return EditProductProperty(Название, Свойство, Параметры);
EndFunction

Function УдалитьСвойствоТовара(Val Свойство, Val Параметры = "") Export
    Return DeleteProductProperty(Свойство, Параметры);
EndFunction

Function ДобавитьВариантСвойстваТовара(Val Значение, Val Свойство, Val Параметры = "") Export
    Return AddProductPropertyVariant(Значение, Свойство, Параметры);
EndFunction

Function ИзменитьВариантСвойстваТовара(Val Значение, Val Свойство, Val Вариант, Val Параметры = "") Export
    Return EditProductPropertyVariant(Значение, Свойство, Вариант, Параметры);
EndFunction

Function УдалитьВариантСвойстваТовара(Val Вариант, Val Параметры = "") Export
    Return DeleteProductPropertyVariant(Вариант, Параметры);
EndFunction

Function ПолучитьСписокЗаказов(Val Параметры = "") Export
    Return GetOrderList(Параметры);
EndFunction

Function СформироватьКлавиатуру(Val МассивКнопок) Export
    Return FormKeyboard(МассивКнопок);
EndFunction

#EndRegion