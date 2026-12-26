<?php

/*
 * Copyright (C) 2026 ox1d3x3
 * All rights reserved.
 *
 * Redistribution and use in source and binary forms, with or without
 * modification, are permitted provided that the following conditions are met:
 *
 * 1. Redistributions of source code must retain the above copyright notice,
 *    this list of conditions and the following disclaimer.
 *
 * 2. Redistributions in binary form must reproduce the above copyright
 *    notice, this list of conditions and the following disclaimer in the
 *    documentation and/or other materials provided with the distribution.
 *
 * THIS SOFTWARE IS PROVIDED ``AS IS'' AND ANY EXPRESS OR IMPLIED WARRANTIES,
 * INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY
 * AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
 * AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY,
 * OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF
 * SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
 * INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN
 * CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE)
 * ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
 * POSSIBILITY OF SUCH DAMAGE.
 */

namespace OPNsense\Vantage\Api;

use OPNsense\Base\ApiMutableModelControllerBase;
use OPNsense\Core\Backend;
use OPNsense\Core\Config;
use OPNsense\Vantage\NetworkMap;

/**
 * Network map device labels: list, add, update and remove custom names, icons and
 * what a device is connected through (drawn as its parent on the map), how (cable, Wi-Fi)
 * and which of the firewall's ports its cable is in.
 * @package OPNsense\Vantage
 */
class NetworkmapController extends ApiMutableModelControllerBase
{
    protected static $internalModelName = 'networkmap';
    protected static $internalModelClass = '\OPNsense\Vantage\NetworkMap';

    public function searchDeviceAction()
    {
        return $this->searchBase('devices.device', ['mac', 'name', 'icon', 'parent', 'link', 'port', 'color', 'type'], 'mac');
    }

    /**
     * the firewall's physical ports, what runs over each, and who is behind which
     * (from the bridges' address tables)
     */
    public function portsAction()
    {
        $out = json_decode(trim((new Backend())->configdRun('vantage networkmap ports')), true);
        return is_array($out) ? $out : ['ports' => [], 'macs' => []];
    }

    /**
     * Internet data per device: the last 24 hours and all time, by MAC
     */
    public function usageAction()
    {
        $out = json_decode(trim((new Backend())->configdRun('vantage networkmap usage')), true);
        return is_array($out) ? $out : ['ok' => false, 'devices' => []];
    }

    /**
     * live speed per device {rates: {address: [in_bps, out_bps]}} from pf's connection counters:
     * a fraction of core's traffic/top (iftop sampling every interface for 2 s, plus reverse DNS)
     */
    public function ratesAction()
    {
        $out = json_decode(trim((new Backend())->configdRun('vantage trafficmap rates')), true);
        return is_array($out) && isset($out['rates']) ? $out : ['ok' => false, 'rates' => (object)[]];
    }

    public function getDeviceAction($uuid = null)
    {
        return $this->getBase('device', 'devices.device', $uuid);
    }

    public function addDeviceAction()
    {
        return $this->addBase('device', 'devices.device');
    }

    public function setDeviceAction($uuid)
    {
        return $this->setBase('device', 'devices.device', $uuid);
    }

    public function delDeviceAction($uuid)
    {
        return $this->delBase('devices.device', $uuid);
    }

    /* ------------------------------------------------------------ forget a device */

    /** the most devices kept as forgotten (the oldest go first) */
    const FORGOTTEN_MAX = 500;

    /** the most devices with a place of their own, and how far from what they connect through */
    const LAYOUT_MAX = 500;
    const LAYOUT_FAR = 20000;

    /** the label fields Undo may put back */
    const LABEL_FIELDS = ['name', 'icon', 'parent', 'link', 'port', 'color', 'type'];

    private static function mac($v)
    {
        $v = strtolower(str_replace('-', ':', trim((string)$v)));
        return preg_match('/^([0-9a-f]{2}:){5}[0-9a-f]{2}$/', $v) ? $v : null;
    }

    private static function macs($v)
    {
        return array_values(array_filter(array_map([self::class, 'mac'], explode(',', (string)$v))));
    }

    /**
     * forgotten devices: mac => when
     * @param NetworkMap|null $mdl
     */
    private function forgottenList($mdl = null)
    {
        $mdl = $mdl ?? new NetworkMap();
        $out = [];
        foreach (explode(',', (string)$mdl->forgotten) as $item) {
            $parts = explode('@', $item, 2);
            $mac = self::mac($parts[0]);
            if ($mac !== null) {
                $out[$mac] = (int)($parts[1] ?? 0);
            }
        }
        return $out;
    }

    private static function forgottenText(array $list)
    {
        arsort($list);
        $list = array_slice($list, 0, self::FORGOTTEN_MAX, true);
        $items = [];
        foreach ($list as $mac => $when) {
            $items[] = $mac . '@' . (int)$when;
        }
        return implode(',', $items);
    }

    /** the two hardware nodes that can also be moved; their position is absolute, not an offset */
    const LAYOUT_HW = ['fw', 'internet'];

    /**
     * moved items: key => [x, y]. A key is a device MAC (offset from what it connects through),
     * or one of the hardware nodes 'fw' / 'internet' (an absolute position on the map).
     * @param NetworkMap|null $mdl
     */
    private function layoutList($mdl = null)
    {
        $mdl = $mdl ?? new NetworkMap();
        $out = [];
        foreach (explode(',', (string)$mdl->layout) as $item) {
            $p = explode(':', $item);
            if (count($p) === 8) {
                $mac = self::mac(implode(':', array_slice($p, 0, 6)));
                if ($mac !== null) {
                    $out[$mac] = [(int)$p[6], (int)$p[7]];
                }
            } elseif (count($p) === 3 && in_array($p[0], self::LAYOUT_HW, true)) {
                $out[$p[0]] = [(int)$p[1], (int)$p[2]];
            }
        }
        return $out;
    }

    private static function layoutText(array $list)
    {
        $items = [];
        foreach ($list as $key => $xy) {
            $isHw = in_array($key, self::LAYOUT_HW, true);
            $mac = $isHw ? $key : self::mac($key);
            if ($mac === null || !is_array($xy) || count($xy) < 2) {
                continue;
            }
            $dx = $xy[0] ?? null;
            $dy = $xy[1] ?? null;
            if (!is_numeric($dx) || !is_numeric($dy) || abs((int)$dx) > self::LAYOUT_FAR || abs((int)$dy) > self::LAYOUT_FAR) {
                continue;
            }
            $items[$mac] = $mac . ':' . (int)round((float)$dx) . ':' . (int)round((float)$dy);
            if (count($items) >= self::LAYOUT_MAX) {
                break;
            }
        }
        return implode(',', $items);
    }

    /** replace the whole arrangement (the page saves once, when Arrange is switched off) */
    private function saveLayout($list)
    {
        return $this->changeMap(function ($mdl) use ($list) {
            $mdl->layout = self::layoutText(is_array($list) ? $list : []);
            return ['result' => 'saved'];
        }, 'Vantage Network Map: arranged');
    }

    /** the device's label node (uuid => node), or null */
    private static function labelOf($mdl, $mac)
    {
        foreach ($mdl->devices->device->iterateItems() as $uuid => $node) {
            if (self::mac((string)$node->mac) === $mac) {
                return [$uuid, $node];
            }
        }
        return null;
    }

    /**
     * why a device can't be forgotten, or ''. In this read-only fork there are no
     * firewall-writing features (Shield/Privacy/profiles) that could still be using a
     * device, so a device can always be forgotten.
     */
    private static function keptBy($mac)
    {
        return '';
    }

    /**
     * one locked change of the Network Map, saved once
     * @param callable $fn function (NetworkMap $mdl): array|null (null = nothing to save)
     */
    private function changeMap($fn, $description)
    {
        $cnf = Config::getInstance();
        $cnf->lock();
        try {
            $mdl = new NetworkMap();
            $res = $fn($mdl);
            if ($res === null || ($res['result'] ?? '') !== 'saved') {
                $cnf->unlock();
                return $res ?? ['result' => 'saved'];
            }
            $msgs = [];
            foreach ($mdl->performValidation() as $msg) {
                $msgs['networkmap.' . $msg->getField()] = $msg->getMessage();
            }
            if ($msgs) {
                $cnf->unlock();
                return ['result' => 'failed', 'validations' => $msgs];
            }
            $mdl->serializeToConfig(false, true);
            $cnf->save(['description' => $description]);
            $cnf->unlock();
            return $res;
        } catch (\Throwable $e) {
            $cnf->unlock();
            return ['result' => 'failed', 'error' => $e->getMessage()];
        }
    }

    /**
     * forget a device: off the map, with its name and icon, until it connects again.
     * Never one a rule still uses (blocked, quarantined, in a profile).
     * Returns the label it had, so Undo can put it back.
     */
    private function forget($mac)
    {
        $mac = self::mac($mac);
        if ($mac === null) {
            return ['result' => 'failed', 'error' => 'invalid MAC address'];
        }
        $kept = self::keptBy($mac);
        if ($kept !== '') {
            return ['result' => 'failed', 'reason' => $kept];
        }
        return $this->changeMap(function ($mdl) use ($mac) {
            $label = null;
            $hit = self::labelOf($mdl, $mac);
            if ($hit !== null) {
                $label = [];
                foreach (self::LABEL_FIELDS as $f) {
                    $label[$f] = (string)$hit[1]->$f;
                }
                $mdl->devices->device->del($hit[0]);
            }
            $list = $this->forgottenList($mdl);
            $list[$mac] = time();
            $mdl->forgotten = self::forgottenText($list);
            // its place on the map goes too (back with Undo)
            $pins = $this->layoutList($mdl);
            $pin = $pins[$mac] ?? null;
            unset($pins[$mac]);
            $mdl->layout = self::layoutText($pins);
            return ['result' => 'saved', 'mac' => $mac, 'label' => $label, 'pin' => $pin];
        }, 'Vantage Network Map: forgot device ' . $mac);
    }

    /**
     * a forgotten device is back: by Undo (with the label it had) or because it connected again
     */
    private function unforget($mac, $label = null, $pin = null)
    {
        $mac = self::mac($mac);
        if ($mac === null) {
            return ['result' => 'failed', 'error' => 'invalid MAC address'];
        }
        return $this->changeMap(function ($mdl) use ($mac, $label, $pin) {
            $list = $this->forgottenList($mdl);
            $changed = isset($list[$mac]);
            unset($list[$mac]);
            $mdl->forgotten = self::forgottenText($list);
            if (is_array($pin) && count($pin) >= 2) {
                $pins = $this->layoutList($mdl);
                if (!isset($pins[$mac])) {
                    $pins[$mac] = [$pin[0] ?? 0, $pin[1] ?? 0];
                    $mdl->layout = self::layoutText($pins);
                    $changed = true;
                }
            }
            if (is_array($label) && self::labelOf($mdl, $mac) === null) {
                $set = ['mac' => $mac];
                foreach (self::LABEL_FIELDS as $f) {
                    if (isset($label[$f]) && is_scalar($label[$f])) {
                        $set[$f] = (string)$label[$f];
                    }
                }
                $mdl->devices->device->Add()->setNodes($set);
                $changed = true;
            }
            return $changed ? ['result' => 'saved', 'mac' => $mac] : null;
        }, 'Vantage Network Map: device back ' . $mac);
    }

    private function input($key)
    {
        $v = $this->request->getPost($key);
        if ($v === null) {
            $v = json_decode((string)$this->request->getRawBody(), true)[$key] ?? null;
        }
        return $v;
    }

    /**
     * GET: the forgotten devices [{mac, t, seen}]: seen = when the every-minute job last saw it
     * (0: not since it was remembered), so the page can tell one that came back while it was closed
     */
    public function forgottenAction()
    {
        return $this->forgottenWith($this->request->get('seen') === '1');
    }

    private function forgottenWith($askSeen)
    {
        // "seen" (when the every-minute profiles job last saw a forgotten device) came
        // from the dropped profiles feature; report 0 ("not seen since"). A forgotten
        // device that reconnects still reappears from the live device list.
        $out = [];
        foreach ($this->forgottenList() as $mac => $when) {
            $out[] = ['mac' => $mac, 't' => $when, 'seen' => 0];
        }
        return ['forgotten' => $out];
    }

    /** POST {mac} */
    public function forgetAction()
    {
        if (!$this->request->isPost()) {
            return ['result' => 'failed', 'error' => 'POST required'];
        }
        return $this->forget($this->input('mac'));
    }

    /** POST {mac, label?}: Undo, or a forgotten device that connected again */
    public function unforgetAction()
    {
        if (!$this->request->isPost()) {
            return ['result' => 'failed', 'error' => 'POST required'];
        }
        return $this->unforget($this->input('mac'), $this->input('label'), $this->input('pin'));
    }

    /* ------------------------------------------------------------ saved groups */

    /** the most saved groups, and the most members in one */
    const GROUPS_MAX = 60;
    const GROUP_MEMBERS_MAX = 500;

    /** the cable colours a group may use (matches the model mask and the page) */
    const GROUP_COLORS = ['blue', 'purple', 'teal', 'amber', 'pink', 'green', 'red', 'slate'];

    /**
     * saved groups, parsed: [['name' => ..., 'color' => ..., 'members' => [mac, ...]], ...]
     * stored as "name~color~mac|mac|..." per group, groups separated by ";;"
     * @param NetworkMap|null $mdl
     */
    private function groupsList($mdl = null)
    {
        $mdl = $mdl ?? new NetworkMap();
        $out = [];
        $raw = (string)$mdl->groups;
        if ($raw === '') {
            return $out;
        }
        foreach (explode(';;', $raw) as $item) {
            $parts = explode('~', $item, 3);
            if (count($parts) !== 3) {
                continue;
            }
            $name = $parts[0];
            $color = $parts[1];
            if ($name === '' || !in_array($color, self::GROUP_COLORS, true)) {
                continue;
            }
            $members = array_values(array_unique(array_filter(array_map([self::class, 'mac'], explode('|', $parts[2])))));
            if (!$members) {
                continue;
            }
            $out[] = ['name' => $name, 'color' => $color, 'members' => $members];
        }
        return $out;
    }

    private static function groupsText(array $list)
    {
        $items = [];
        foreach ($list as $g) {
            if (!is_array($g)) {
                continue;
            }
            $name = trim((string)($g['name'] ?? ''));
            // keep the serialisation safe: drop the separators and control characters from names
            $name = preg_replace('/[~;|\x00-\x1f]/', '', $name);
            $name = mb_substr($name, 0, 48);
            $color = (string)($g['color'] ?? '');
            if ($name === '' || !in_array($color, self::GROUP_COLORS, true)) {
                continue;
            }
            $members = [];
            foreach ((array)($g['members'] ?? []) as $m) {
                $mac = self::mac($m);
                if ($mac !== null && !in_array($mac, $members, true)) {
                    $members[] = $mac;
                }
                if (count($members) >= self::GROUP_MEMBERS_MAX) {
                    break;
                }
            }
            if (!$members) {
                continue;
            }
            $items[] = $name . '~' . $color . '~' . implode('|', $members);
            if (count($items) >= self::GROUPS_MAX) {
                break;
            }
        }
        return implode(';;', $items);
    }

    /** replace all saved groups (the page saves the whole set) */
    private function saveGroups($list)
    {
        return $this->changeMap(function ($mdl) use ($list) {
            $mdl->groups = self::groupsText(is_array($list) ? $list : []);
            return ['result' => 'saved'];
        }, 'Vantage Network Map: groups');
    }

    /** GET: the saved groups [{name, color, members[]}] */
    public function groupsAction()
    {
        return ['groups' => $this->groupsList()];
    }

    /** POST {groups: [{name, color, members[]}]}: the whole set ([] = none) */
    public function saveGroupsAction()
    {
        if (!$this->request->isPost()) {
            return ['result' => 'failed', 'error' => 'POST required'];
        }
        return $this->saveGroups($this->input('groups'));
    }

    /** GET: the arrangement {mac: [dx, dy]} */
    public function layoutAction()
    {
        return ['layout' => (object)$this->layoutList()];
    }

    /** POST {layout: {mac: [dx, dy]}}: the whole arrangement ({} = back to automatic) */
    public function saveLayoutAction()
    {
        if (!$this->request->isPost()) {
            return ['result' => 'failed', 'error' => 'POST required'];
        }
        return $this->saveLayout($this->input('layout'));
    }
}
