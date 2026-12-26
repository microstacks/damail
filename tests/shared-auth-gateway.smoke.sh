#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

gateway=$(sed 's@http://damail.microstacks.local {@http://damail.microstacks.local:28879 {@; s@https://damail.microstacks.local {@:28880 {@; /^[[:space:]]*tls /d; s/127\.0\.0\.1:80/127.0.0.1:28881/g' shared-auth.Caddyfile)
fixture='
:28881 {
	route {
		handle /api/stack/check {
			route {
				@ready header_regexp Cookie owner=valid
				respond @ready 204
				redir * /login 303
			}
		}
		header /api/stack/logout X-Fixture-Logout revoked
		redir /api/stack/logout / 303
		respond /api/stack/bridge SESSION_BRIDGE
		@login_callback {
			path /login
			query ticket=*
		}
		respond @login_callback "SHARED_AUTH_CALLBACK{http.request.uri.query}"
		respond /login DAMAIL_LOGIN
		respond /_stack/auth/start SHARED_AUTH
		respond /assets/login.js LOGIN_ASSET
		respond /api/auth/status SESSION_STATUS
		redir /google /api/oauth/google/start?via=stack 303
		respond /google/token PRIVATE_ONLY
		redir /microsoft /api/oauth/microsoft/authorize 303
		respond /microsoft/token PRIVATE_ONLY
		respond /oauth/result OAUTH_RESULT_PAGE
		respond /api/oauth/microsoft/complete "OUTLOOK_COMPLETION:{http.request.uri.query}"
		respond / DAMAIL
	}
}
'
cid=$(docker create --entrypoint /bin/sh -e "CONFIG=$gateway
$fixture" caddy:2 -ec '
	printf "%s\n" "$CONFIG" > /tmp/Caddyfile
	caddy run --config /tmp/Caddyfile --adapter caddyfile >/tmp/caddy.log 2>&1 &
	pid=$!
	trap "kill $pid 2>/dev/null || true" EXIT
	for i in 1 2 3 4 5; do
		if nc -z -w 1 127.0.0.1 28879 && nc -z -w 1 127.0.0.1 28880; then break; fi
		sleep 1
	done
	check() {
		response=$({
			printf "%s %s HTTP/1.1\r\nHost: damail.microstacks.local\r\nCookie: %s\r\nConnection: close\r\n\r\n" "$1" "$2" "$3"
			sleep 0.2
		} | nc -w 4 127.0.0.1 "${5:-28880}" | tr -d "\r")
		printf "%s %s: " "$1" "$2"
		printf "%s\n" "$response" | grep -m 1 -Fx "$4" ||
			{ printf "%s\n" "$response"; cat /tmp/caddy.log; exit 1; }
	}
	check POST /logout "" "HTTP/1.1 308 Permanent Redirect" 28879
	check GET "/login?next=%2Fmail" "" "Location: https://damail.microstacks.local/login?next=%2Fmail" 28879
	check GET / "" "Location: /login"
	check GET /login "" DAMAIL_LOGIN
	check GET /_stack/auth/start "" SHARED_AUTH
	check GET /assets/login.js "" LOGIN_ASSET
	check GET /api/auth/status "" "Location: /login"
	check POST /api/auth/login "" "Location: /login"
	check GET "/login?ticket=fixture&state=fixture" "" "SHARED_AUTH_CALLBACKticket=fixture&state=fixture"
	check GET /api/stack/bridge "" SESSION_BRIDGE
	check GET / owner=valid DAMAIL
	check POST /logout owner=valid "Location: /"
	check POST /logout owner=valid "X-Fixture-Logout: revoked"
	check GET /logout "" "Location: /"
	check GET /google "" "Location: /login"
	check GET /google owner=valid "Location: /api/oauth/google/start?via=stack"
	check POST /google/token owner=valid "HTTP/1.1 404 Not Found"
	check GET /microsoft "" "Location: /login"
	check GET /microsoft owner=valid "Location: /api/oauth/microsoft/authorize"
	check POST /microsoft/token owner=valid "HTTP/1.1 404 Not Found"
	check GET /microsoft/attempts owner=valid "HTTP/1.1 404 Not Found"
	attempt=$(printf "%043d" 0)
	check GET "/google/complete?attempt=$attempt" owner=valid "Location: /oauth/result?provider=google&broker_attempt=$attempt&pipes_returned=1"
	check GET "/google/complete?attempt=$attempt" "" "Location: /login"
	check GET "/google/complete?attempt=fixture" owner=valid "HTTP/1.1 400 Bad Request"
	check GET "/oauth/result?provider=google&broker_attempt=$attempt&pipes_returned=1" owner=valid OAUTH_RESULT_PAGE
	check GET "/microsoft/complete?attempt=fixture" owner=valid "OUTLOOK_COMPLETION:microsoft_attempt=fixture"
	check GET "/microsoft/complete?attempt=fixture" "" "Location: /login"
	check GET /api/stack/check owner=valid "HTTP/1.1 404 Not Found"
')
trap 'docker rm -f "$cid" >/dev/null' EXIT
docker start "$cid" >/dev/null
status=$(docker wait "$cid")
docker logs "$cid"
test "$status" = 0
