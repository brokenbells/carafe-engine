// Fetches each URL given on the command line with WinHTTP (Wine's TLS goes through GnuTLS) and
// prints its status; exits 1 if any isn't 200.
var failed = 0;
for (var i = 0; i < WScript.Arguments.length; i++) {
    var url = WScript.Arguments(i);
    try {
        var request = new ActiveXObject("WinHttp.WinHttpRequest.5.1");
        request.Open("GET", url, false);
        request.Send();
        WScript.Echo(request.Status + " " + url);
        if (request.Status != 200) failed = 1;
    } catch (e) {
        WScript.Echo("error " + url + ": " + e.message);
        failed = 1;
    }
}
WScript.Quit(failed);
