#!/usr/local/bin/php
<?php

/*
 * Register/remove a cron job that runs the Vantage auto-update, via OPNsense's
 * own Cron model (so it persists in config and survives reboots). The cron
 * command is a configd action named "vantageupdate run" — setup-autoupdate.sh
 * installs that action before calling this. Mirrors the plugin's setup_cron.php.
 *
 *   autoupdate_cron.php install   add the hourly job (if missing)
 *   autoupdate_cron.php remove    delete it
 */
require_once('/usr/local/opnsense/mvc/script/load_phalcon.php');

use OPNsense\Core\Config;
use OPNsense\Cron\Cron;

const ORIGIN = 'Vantage AutoUpdate';
const COMMAND = 'vantageupdate run';

$action = $argv[1] ?? '';
$cnf = Config::getInstance();

try {
    $cnf->lock();
    $mdl = new Cron();
    $found = [];
    foreach ($mdl->jobs->job->iterateItems() as $uuid => $job) {
        if ((string)$job->origin === ORIGIN || (string)$job->command === COMMAND) {
            $found[$uuid] = $job;
        }
    }

    if ($action === 'install') {
        if (count($found)) {
            $cnf->unlock();
            echo "exists" . PHP_EOL;
            exit(0);
        }
        $uuid = $mdl->newDailyJob(ORIGIN, COMMAND, 'Vantage: pull latest and refresh the local repo', '*', '1');
        $job = $mdl->getNodeByReference('jobs.job.' . $uuid);
        $job->minutes = '23';   /* once an hour at :23 */
        $job->hours = '*';
        $errors = $mdl->performValidation();
        if (count($errors)) {
            $msg = [];
            foreach ($errors as $e) {
                $msg[] = $e->getField() . ': ' . $e->getMessage();
            }
            $cnf->unlock();
            fwrite(STDERR, 'cron job not valid: ' . implode('; ', $msg) . PHP_EOL);
            exit(1);
        }
        $mdl->serializeToConfig();
        $cnf->save(['description' => 'Vantage: auto-update cron']);
        $cnf->unlock();
        echo "ok" . PHP_EOL;
    } elseif ($action === 'remove') {
        if (!count($found)) {
            $cnf->unlock();
            echo "none" . PHP_EOL;
            exit(0);
        }
        foreach (array_keys($found) as $uuid) {
            $mdl->jobs->job->del($uuid);
        }
        $mdl->serializeToConfig(false, true);
        $cnf->save(['description' => 'Vantage: removed the auto-update cron']);
        $cnf->unlock();
        echo "ok" . PHP_EOL;
    } else {
        $cnf->unlock();
        fwrite(STDERR, 'usage: autoupdate_cron.php install|remove' . PHP_EOL);
        exit(2);
    }
} catch (Throwable $e) {
    $cnf->unlock();
    fwrite(STDERR, 'could not update the cron job: ' . $e->getMessage() . PHP_EOL);
    exit(1);
}
