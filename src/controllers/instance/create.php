<?php
/*
    This file is part of the B2 package <http://github.com/yesbabylon/b2>
    Some Rights Reserved, Yesbabylon, 2026
    Licensed under MIT License <https://opensource.org/licenses/MIT>
*/

/**
 * Creates a user instance with the specified data.
 *
 * @param array{
 *          USERNAME: string,
 *          PASSWORD: string,
 *          INSTANCE_TYPE?: string,
 *          CIPHER_KEY?: string,
 *          HTTPS_REDIRECT?: string,
 *          MEM_LIMIT?: string,
 *          CPU_LIMIT?: string,
 *          INIT?: boolean
 *        }                             $data   The data for the new instance.
 * @return array{code: int, body: string}
 * @throws Exception
 */
function instance_create(array $data): array {

    // check env for required binaries

    if (!shell_exec('command -v git')) {
        // "Git not found. Please install Git before running this script."
        throw new InvalidArgumentException("missing_git", 400);
    }

    if (!shell_exec('command -v docker')) {
        // "Docker not found. Please install Docker before running this script."
        throw new InvalidArgumentException("missing_docker", 400);
    }

    // check presence of mandatory params

    if(!isset($data['USERNAME'])) {
        throw new InvalidArgumentException("missing_USERNAME", 400);
    }

    if(!isset($data['PASSWORD'])) {
        throw new InvalidArgumentException("missing_PASSWORD", 400);
    }

    // check params validity

    if(!is_string($data['USERNAME']) || empty($data['USERNAME'])) {
        throw new InvalidArgumentException("invalid_USERNAME", 400);
    }

    // Linux user names are limited to 32 characters.
    if(strlen($data['USERNAME']) > 32) {
        throw new InvalidArgumentException("invalid_USERNAME_length", 400);
    }

    if(preg_match('/^(?!\-)(?:[a-zA-Z0-9\-]{1,63}\.)+[a-zA-Z]{2,}$/', $data['USERNAME']) === 0) {
        throw new InvalidArgumentException("invalid_USERNAME", 400);
    }

    if(instance_exists($data['USERNAME'])) {
        throw new InvalidArgumentException("instance_already_exists", 400);
    }

    if(!is_string($data['PASSWORD']) || strlen($data['PASSWORD']) < 8 || strlen($data['PASSWORD']) > 70) {
        throw new InvalidArgumentException("invalid_PASSWORD", 400);
    }

    if(isset($data['CIPHER_KEY'])) {
        $cipher_key = is_string($data['CIPHER_KEY'])
            ? base64_decode($data['CIPHER_KEY'], true)
            : false;

        if(
            $cipher_key === false
            || strlen($cipher_key) !== SODIUM_CRYPTO_SECRETBOX_KEYBYTES
            || base64_encode($cipher_key) !== $data['CIPHER_KEY']
        ) {
            throw new InvalidArgumentException("invalid_CIPHER_KEY", 400);
        }

        $data['CIPHER_KEY'] = bin2hex($cipher_key);
    }

    if(isset($data['HTTPS_REDIRECT']) && !in_array($data['HTTPS_REDIRECT'], ['redirect', 'noredirect'])) {
        throw new InvalidArgumentException("invalid_HTTPS_REDIRECT", 400);
    }

    if(isset($data['MEM_LIMIT']) && (!is_string($data['MEM_LIMIT']) || !preg_match('/^\d+[MG]$/', strtoupper($data['MEM_LIMIT'])))) {
        throw new InvalidArgumentException("invalid_MEM_LIMIT", 400);
    }

    if(isset($data['CPU_LIMIT']) && !is_numeric($data['CPU_LIMIT']) ) {
        throw new InvalidArgumentException("invalid_CPU_LIMIT", 400);
    }

    if(isset($data['INSTANCE_TYPE']) && (!is_string($data['INSTANCE_TYPE']) || empty($data['INSTANCE_TYPE']))) {
        throw new InvalidArgumentException("invalid_INSTANCE_TYPE", 400);
    }

    if(isset($data['INIT']) && !is_bool($data['INIT'])) {
        if(is_string($data['INIT'])) {
            $data['INIT'] = in_array(strtolower($data['INIT']), ['1', 'true', 'yes']);
        }
        elseif(is_int($data['INIT'])) {
            $data['INIT'] = $data['INIT'] === 1;
        }
        else {
            throw new InvalidArgumentException("invalid_INIT", 400);
        }
    }

    $default_data = [
        'CIPHER_KEY'        => bin2hex(sodium_crypto_secretbox_keygen()),
        'INSTANCE_TYPE'     => 'equal',
        'HTTPS_REDIRECT'    => 'noredirect',
        'MEM_LIMIT'         => '1000M',
        'CPU_LIMIT'         => '1',
        'EQ_MEM_FREE_LIMIT' => '256M',
        'INIT'              => false
    ];

    // assign default values for non-mandatory parameters if not provided
    $data = array_merge($default_data, $data);

    $instance_type_dir = BASE_DIR . "/conf/instance/{$data['INSTANCE_TYPE']}";
    if(!preg_match('/^[A-Za-z0-9_-]+$/', $data['INSTANCE_TYPE']) || !is_dir($instance_type_dir)) {
        throw new InvalidArgumentException("invalid_INSTANCE_TYPE", 400);
    }

    if($data['INIT'] && !is_file("$instance_type_dir/init.sh")) {
        throw new InvalidArgumentException("missing_init", 400);
    }

    // $create_equal_instance_bash = BASE_DIR.'/conf/instance/create.bash';

    // Create specific log file for creation to record creation instance
    $log_file = BASE_DIR . '/logs/instance_create_' . $data['USERNAME'] . '-' . date('YmdHis') . '.log';

    // Execute create equal instance bash that will use previously set env variables
    // exec("bash $create_equal_instance_bash > $log_file 2>&1");

    $USERNAME = $data['USERNAME'];
    $PASSWORD = $data['PASSWORD'];
    $INSTANCE_TYPE = $data['INSTANCE_TYPE'];

    // create a new user and set password
    exec("id -u $USERNAME >/dev/null 2>&1 || adduser --force-badname --disabled-password --gecos ',,,' $USERNAME");
    exec("echo '$USERNAME:$PASSWORD' | chpasswd");

    // allow user to open the restricted shell of its instance
    exec("usermod -a -G b2-instance-shell $USERNAME");

    // add user directories
    exec("mkdir -p /home/$USERNAME/import /home/$USERNAME/export /home/$USERNAME/www");
    exec("usermod -d /home/$USERNAME/www $USERNAME");
    exec("chown root:$USERNAME /home/$USERNAME/www");
    exec("chmod 2775 /home/$USERNAME/www");

    // define ssh-login as default shell for user
    // #memo - ssh-login is expected to have been installed in /usr/local/bin/ssh-login by the install script
    exec("chsh -s /usr/local/bin/ssh-login $USERNAME");

    // restart SFTP service
    exec("systemctl restart vsftpd");

    // Créer un dossier pour le mode maintenance
    exec("mkdir -p /srv/docker/nginx/html/$USERNAME");

    file_put_contents($log_file, "User created and configured.\n", FILE_APPEND | LOCK_EX);

    $data['EXTERNAL_IP_ADDRESS'] = trim(shell_exec("ip -4 addr show ens3 | grep -oP '(?<=inet\\s)\\d+(\\.\\d+){3}'"));

    $explicit_env_keys = [
        'USERNAME'              => "Username should be FQDN as defined in DNS (e.g. example.com)",
        'PASSWORD'              => "Password for the user",
        'CIPHER_KEY'            => "64-character hexadecimal Secretbox key for secrets encryption and decryption",
        'HTTPS_REDIRECT'        => "Whether HTTP requests should be redirected to their HTTPS equivalent",
        'EXTERNAL_IP_ADDRESS'   => "Relay host public IP address to allow container calling itself",
        'MEM_LIMIT'             => "Memory limit for the container",
        'CPU_LIMIT'             => "CPU limit for the container",
        'EQ_MEM_FREE_LIMIT'     => "Memory free limit for the container"
    ];

    $env = '';
    foreach($explicit_env_keys as $key => $comment) {
        if(!array_key_exists($key, $data)) {
            continue;
        }
        $env .= "# $comment" . PHP_EOL;
        $env .= $key . '=' . $data[$key] . PHP_EOL . PHP_EOL;
    }

    $env .= "# ADDITIONAL VARIABLES" . PHP_EOL;
    foreach(array_diff_key($data, $explicit_env_keys) as $key => $value) {
        if(!preg_match('/^[A-Za-z_][A-Za-z0-9_]*$/', $key)) {
            continue;
        }

        if(is_bool($value)) {
            $value = $value ? 'true' : 'false';
        }
        elseif($value === null) {
            $value = '';
        }
        elseif(is_array($value) || is_object($value)) {
            $value = json_encode($value, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
            if($value === false) {
                $value = '';
            }
        }
        else {
            $value = (string) $value;
        }

        // assign value with proper escaping for single quotes in bash
        $env .= PHP_EOL . $key . "='" . str_replace("'", "'\"'\"'", $value) . "'";
    }

    $env_file = "/home/$USERNAME/.env";
    file_put_contents($env_file, $env.PHP_EOL);

    file_put_contents($log_file, ".env file created.\n", FILE_APPEND | LOCK_EX);

    // copy configuration files
	$dir = BASE_DIR . "/conf/instance/$INSTANCE_TYPE";

	if(!is_dir($dir)) {
		throw new RuntimeException("invalid_instance_type", 500);
	}

	foreach(glob("$dir/*") ?: [] as $f) {
        if(!is_file($f)) {
            continue;
        }

        $dest = "/home/$USERNAME/".basename($f);
        if(copy($f, $dest)) {
            // if it's a .sh file, make it executable
            if(substr($dest, -3) === '.sh') {
                chmod($dest, 0755);
            }
        }
	}

    // Replace instance- and host-specific placeholders in docker-compose.yml.
    $hash = substr(md5($USERNAME), 0, 5);
    $docker_compose_path = "/home/$USERNAME/docker-compose.yml";
    $docker_compose_content = file_get_contents($docker_compose_path);
    $docker_compose_content = strtr($docker_compose_content, [
        '{{db_ID}}'                => 'db_'.$hash,
        '{{host_BACKUP_HOST}}'     => (string) getenv('BACKUP_HOST'),
        '{{host_REPLICA_HOST}}'    => (string) getenv('REPLICA_HOST'),
        '{{host_PUBLIC_IP}}'       => (string) getenv('PUBLIC_IP'),
        '{{host_PRIVATE_IP}}'      => (string) getenv('PRIVATE_IP'),
        '{{host_INSTANCES_COUNT}}' => (string) count(get_instances())
    ]);
    file_put_contents($docker_compose_path, $docker_compose_content);

    file_put_contents($log_file, "Instance successfully created.\n", FILE_APPEND | LOCK_EX);

    if($data['INIT']) {
        // init instance in background
        exec("nohup bash -c 'cd /home/$USERNAME && ./init.sh' > /root/b2/logs/init-$USERNAME.log 2>&1 &");

        file_put_contents($log_file, "Instance init triggered.\n", FILE_APPEND | LOCK_EX);
    }

    return [
        'code' => 201,
        'body' => [ 'result' => 'instance_successfully_created' ]
    ];
}
