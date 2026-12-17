---
sidebar_label: Servers
sidebar_position: 2
sidebar_class_name: Servers
---

# STDIO and HTTP servers

The commands `oint server stdio` and `oint server http` keep the process open. Another program sends requests and reads responses without starting `oint` again for every call.

A request line names the library and the method the same way as a one-shot `oint` call. The library name is written in lowercase and is case-sensitive. The method name is not case-sensitive. Parameters are the same as in the method help: the full name `--parameter` and the short name. Methods that a one-shot `oint` does not run are available through the server. A SQLite connection is opened once and stays alive inside the process.

## Shared by both servers

An external component object in the response is replaced with a key of the form `{oint-…}`. The same key in a parameter of the next request substitutes the live object. An unknown key is passed to the method as an ordinary string.

Binary data returned as the whole method result arrives in STDIO as a string with the prefix `BASE64:`. In HTTP it is an `application/octet-stream` body with the same bytes. If the bytes sit inside a collection and the response is assembled as JSON, the string starts with `oint-base64:`.

A method call error is returned as text. The server process keeps accepting the next requests. The exact stack text is not fixed.

## STDIO

```powershell
oint server stdio
```

Optional parameters:

| Parameter | Purpose |
|-----------|---------|
| `--sprt` | String at the end of the response. An empty value sets a line break as the boundary |
| `--bsprt` | The same string also at the start of the response. Off by default |
| `--enc` | Encoding of input and output. By default the shell encoding is left as is |

One request is one line. An empty line is skipped. The first word is the library, the second is the method, then the parameters. A parameter value lasts until the next known parameter name and may contain spaces. A value that itself matches a parameter name starts a new parameter.

One word without a method is a service command:

- `help` — text that contains the commands `exit`, `vars`, and `clear`
- `exit` — the process ends with code 0
- `vars` — one line per process variable: key and type. If there are no variables, the response body is empty
- `clear` — clears the variables and returns exactly `OK`
- any other word — the text `Missing method or command name!`

An unknown library or method returns the text `Error in method or command name!`. A broken parameter order returns `Check the order and escaping when entering a command!`.

The response body is the method result with edge spaces kept. The separator is appended after the body. An empty separator means a line break, so a single-line response is read as one line. A given separator is appended as is and is the boundary of a multiline response. `--bsprt false` does not put the separator at the start: the string `false` stays false. `--bsprt true` puts the same separator before the body. The response reaches the client immediately, not with the next request.

```powershell
oint server stdio --sprt ### --bsprt false
```

The request `clear` returns `OK###`. With `--bsprt true` the same request returns `###OK###`.

## HTTP

```powershell
oint server http --port 8080
```

The port is required. `--post` is on by default, `--get` is off, `--janx` is off, and `--auth` is empty. An empty `--auth` does not check the header. A non-empty `--auth` requires the `Authorization` header to match the string as a whole. A wrong or missing value is response 401.

The library and the method are the last two non-empty path segments. A trailing slash does not change this. A prefix before these two segments does not select another command. For example, `POST /sqlite/ExecuteSQLQuery`.

POST reads the body by `Content-Type`:

- `application/json`
- `application/x-janx`
- `application/x-www-form-urlencoded`
- `multipart/form-data`

Field names are parameter names without dashes. When GET is enabled, it takes parameters from the query string.

A disabled method returns 405 and the text `Use of the specified HTTP method is not allowed!`. An unsupported type returns 415 and the text `Unsupported Content-Type. Available values: application/json, application/x-janx, application/x-www-form-urlencoded, multipart/form-data`. Invalid JSON is 400 and `Request body is not valid JSON!`. Invalid Janx is 400 and `Request body is not valid Janx!`. An empty form is 400 and `Form data not found in request body!`. A path without a library or a method is 400 and `Missing method and/or command name!`. A bad call is 400 and the text `Check the order and escaping when entering the command!` together with the command and method names.

A successful response is 200. A collection is serialized as JSON (`application/json;charset=utf-8`) or, with `--janx`, as Janx (`application/x-janx`). A string is `text/plain;charset=utf-8`. Binary data returned as a whole is `application/octet-stream`. An empty result writes no body.

Any HTTP error is the assigned code and a body with the structure `result = false`, `error = text`. With `--janx` this structure is also sent as Janx, not as plain text. Responses 401, 405, and 415 use the same structure.

The server listens for one run. If the port did not open or the server stopped, the process exits and shows the error. There is no second start and no pause.

```powershell
oint server http --port 8080 --post false --get true
```

In this run POST receives 405, and GET parameters are read from the query string.
