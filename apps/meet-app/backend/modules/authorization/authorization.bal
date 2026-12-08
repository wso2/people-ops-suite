// Copyright (c) 2025 WSO2 LLC. (https://www.wso2.com).
//
// WSO2 LLC. licenses this file to you under the Apache License,
// Version 2.0 (the "License"); you may not use this file except
// in compliance with the License.
// You may obtain a copy of the License at
//
// http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing,
// software distributed under the License is distributed on an
// "AS IS" BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY
// KIND, either express or implied.  See the License for the
// specific language governing permissions and limitations
// under the License. 
import ballerina/http;
import ballerina/jwt;
import ballerina/log;

public configurable AppRoles authorizedRoles = ?;

# x-jwt-assertion is Choreo's own backend JWT -- signed by the Choreo gateway itself, not
# by Asgardeo and JWTIssuer is the fixed literal that Choreo stamps on every backend JWT. JWTAudience is
# left unset unless this component's "End User Token Audiences" has been explicitly configured in Choreo
configurable readonly & AuthConfig authConfig = ?;

function buildJwtValidatorConfig() returns jwt:ValidatorConfig {
    jwt:ValidatorConfig validatorConfig = {
        issuer: authConfig.JWTIssuer,
        clockSkew: 60d,
        signatureConfig: {
            jwksConfig: {url: authConfig.JWKSEndPoint}
        }
    };
    
    // One audience or several, as comma-separated client IDs in one string. With a list,
    // jwt:validate passes a token whose `aud` matches ANY entry -- which is what lets two
    // different clients (the meet-app webapp and One WSO2, each with its own client ID) call
    // this one backend. Unset or blank means no audience check at all, as before.
    //
    // Brackets and quotes are dropped before splitting, so a value written as `["id1","id2"]`
    // -- what Choreo's form saves when someone tries to enter an array -- reads the same as
    // `id1, id2`. Client IDs never contain those characters, so a single ID is unaffected.
    string? audience = authConfig.JWTAudience;
    boolean configured = audience is string && audience.trim() != "";
    string[] accepted = [];
    boolean hadEmptyEntry = false;
    if audience is string && configured {
        foreach string part in re `,`.split(re `[\[\]"']`.replaceAll(audience, "")) {
            string entry = part.trim();
            if entry == "" {
                hadEmptyEntry = true;
            } else if accepted.indexOf(entry) == () {
                accepted.push(entry);
            }
        }
    }
    if hadEmptyEntry {
        // Skipped rather than failing startup: a stray comma is a typo, and refusing to start
        // would take down every listener in this service over it.
        log:printWarn("JWTAudience has an empty entry (check for a stray comma); it was ignored.");
    }
    if accepted.length() == 1 {
        validatorConfig.audience = accepted[0];
    } else if accepted.length() > 1 {
        validatorConfig.audience = accepted;
    } else if configured {
        // Treated as unset, like a blank string -- but said out loud: a value that parses to
        // no usable entries is almost certainly a misconfiguration, and failing closed instead
        // would reject every request (jwt:validate refuses all tokens against an empty list).
        log:printWarn("JWTAudience is set but has no usable entries; the audience check is DISABLED.");
    }
    if accepted.length() > 0 {
        // Client IDs are not secrets. Logged so what was actually loaded is visible, rather
        // than inferred from "invalid audience" errors.
        log:printInfo("JWT audience check configured.", audiences = accepted);
    }
    return validatorConfig;
}

final readonly & jwt:ValidatorConfig jwtValidatorConfig = buildJwtValidatorConfig().cloneReadOnly();

# To handle authorization for each resource function invocation.
public isolated service class JwtInterceptor {

    *http:RequestInterceptor;

    isolated resource function default [string... path](http:RequestContext ctx, http:Request req)
        returns http:NextService|http:Forbidden|http:Unauthorized|http:InternalServerError|error? {

        
        string|error idToken = req.getHeader(JWT_ASSERTION_HEADER);
        if idToken is error {
            string errorMsg = "Missing invoker info header!";
            log:printError(errorMsg, idToken);
            return <http:InternalServerError>{
                body: {
                    message: errorMsg
                }
            };
        }

        jwt:Payload|jwt:Error validationResult = jwt:validate(idToken, jwtValidatorConfig);
        if validationResult is jwt:Error {
            string errorMsg = "JWT validation failed!";
            log:printError(errorMsg, validationResult);
            return <http:Unauthorized>{body: {message: "Invalid token!"}};
        }

        CustomJwtPayload|error userInfo = validationResult.cloneWithType(CustomJwtPayload);
        if userInfo is error {
            string errorMsg = "Malformed Invoker info object!";
            log:printError(errorMsg, userInfo);
            return <http:InternalServerError>{body: {message: errorMsg}};
        }

        foreach anydata role in authorizedRoles.toArray() {
            if userInfo.groups.some(r => r === role) {
                ctx.set(HEADER_USER_INFO, userInfo);
                return ctx.next();
            }
        }

        log:printError(
                string `${userInfo.email} is missing required permissions, only has ${userInfo.groups.toBalString()}`);

        return <http:Forbidden>{body: {message: "Insufficient privileges!"}};
    }
}

# Builds the validator for SERVICE callers (client-credentials tokens), which carry no user,
# email or groups. Signature, issuer and expiry are checked, but not the audience: the caller
# is restricted by its client id instead (`authorizeServiceCaller`).
#
# + issuer - Expected `iss`, e.g. Asgardeo's `https://api.asgardeo.io/t/<org>/oauth2/token`
# + jwksUrl - The issuer's signing keys, e.g. `https://api.asgardeo.io/t/<org>/oauth2/jwks`
# + return - The validator config
public isolated function serviceTokenValidator(string issuer, string jwksUrl)
        returns readonly & jwt:ValidatorConfig => {
    issuer,
    clockSkew: 60d,
    signatureConfig: {
        jwksConfig: {url: jwksUrl}
    }
};

# Authorizes a service (machine) caller from the OAuth2 access token it sends itself
# (`Authorization: Bearer <jwt>`), for endpoints the Choreo gateway does not authenticate.
# The token must be valid for `validator`, and its `azp` or `client_id` claim must be one of
# `allowedClients` -- the same rule echo-backend applies to meet-app's own service token.
#
# + authorization - The raw `Authorization` header value, if any
# + validator - Built by `serviceTokenValidator`
# + allowedClients - OAuth2 client ids allowed to call
# + return - The caller's client id, or an error saying why it was refused
public isolated function authorizeServiceCaller(string? authorization, readonly & jwt:ValidatorConfig validator,
        readonly & string[] allowedClients) returns string|error {
    // The scheme is case-insensitive (RFC 7235 section 2.1); the token is not.
    if authorization is () || authorization.length() < 7 || authorization.substring(0, 7).toLowerAscii() != "bearer " {
        return error("Missing or malformed Authorization header.");
    }
    string token = authorization.substring(7).trim();
    if token == "" {
        return error("Empty bearer token.");
    }
    jwt:Payload payload = check jwt:validate(token, validator);
    foreach string claim in ["azp", "client_id"] {
        anydata value = payload[claim];
        if value is string && allowedClients.indexOf(value) != () {
            return value;
        }
    }
    return error(string `Service token from a client that is not allowed (azp=${payload["azp"].toString()}, `
            + string `client_id=${payload["client_id"].toString()}).`);
}

# The Choreo backend JWT validator WITHOUT the audience check, for internal endpoints that
# admit both service callers and admins. The audience lists the web apps' client ids, which a
# service caller's token does not carry; those endpoints restrict callers by client id or
# group instead (`authorizeAdminOrService`).
final readonly & jwt:ValidatorConfig gatewayValidatorAnyAudience = {
    issuer: authConfig.JWTIssuer,
    clockSkew: 60d,
    signatureConfig: {
        jwksConfig: {url: authConfig.JWKSEndPoint}
    }
};

# The token was missing, malformed or did not validate.
public type CallerUnauthenticated distinct error;

# The token is valid but its caller is neither an allowed service nor a SALES_ADMIN.
public type CallerForbidden distinct error;

# Authorizes a caller of an internal endpoint behind Choreo's gateway security, from the
# backend JWT the gateway passes in `x-jwt-assertion`. Two kinds of caller are admitted:
# a service, whose `azp` or `client_id` is in `allowedClients`, and a person in SALES_ADMIN.
#
# + assertion - The `x-jwt-assertion` header value, if any
# + allowedClients - OAuth2 client ids of the services allowed to call
# + return - Who is calling (`client:<id>` or the admin's email), or why they were refused
public isolated function authorizeAdminOrService(string? assertion, readonly & string[] allowedClients)
        returns string|CallerUnauthenticated|CallerForbidden {
    if assertion is () || assertion.trim() == "" {
        return error CallerUnauthenticated("Missing invoker info header.");
    }
    jwt:Payload|jwt:Error payload = jwt:validate(assertion, gatewayValidatorAnyAudience);
    if payload is jwt:Error {
        return error CallerUnauthenticated("JWT validation failed.", payload);
    }
    return adminOrServiceCaller(payload, allowedClients);
}

# Decides, from a validated token's claims, whether its caller is an allowed service or a
# SALES_ADMIN. A service is matched first: a client-credentials token has no groups.
#
# + payload - The validated token's claims
# + allowedClients - OAuth2 client ids of the services allowed to call
# + return - `client:<id>` for a service, the admin's email for a person, or CallerForbidden
isolated function adminOrServiceCaller(jwt:Payload payload, readonly & string[] allowedClients)
        returns string|CallerForbidden {
    foreach string claim in ["azp", "client_id"] {
        anydata value = payload[claim];
        if value is string && allowedClients.indexOf(value) != () {
            return string `client:${value}`;
        }
    }
    CustomJwtPayload|error user = payload.cloneWithType(CustomJwtPayload);
    if user is CustomJwtPayload && checkPermissions([authorizedRoles.SALES_ADMIN], user.groups) {
        return user.email;
    }
    return error CallerForbidden(string `Caller is neither an allowed service nor a Sales admin `
            + string `(azp=${payload["azp"].toString()}, client_id=${payload["client_id"].toString()}).`);
}
