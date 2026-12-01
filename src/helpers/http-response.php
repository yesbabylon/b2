<?php
/*
    This file is part of the B2 package <http://github.com/yesbabylon/b2>
    Some Rights Reserved, Yesbabylon, 2026
    Licensed under MIT License <https://opensource.org/licenses/MIT>
*/

/**
 * Outputs JSON as an HTTP response with the specified body, and sets HTTP response code according to given status code.
 *
 * @param $body
 * @param $status_code
 * @param array $headers
 * @return void
 */
function send_http_response($body, $status_code, array $headers = []): void {
    // Set the HTTP response status code
    http_response_code($status_code);

    // Set the Content-Type header to indicate JSON response
    header('Content-Type: application/json');

    foreach($headers as $name => $value) {
        header($name . ': ' . $value);
    }

    $json_response = $body;

    if(is_array($body)) {
        // Convert the response data to JSON format
        $json_response = json_encode($body, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);

        if(!$json_response) {
            $json_response = '{}';
        }
    }

    // Output the JSON response
    echo $json_response;
}
