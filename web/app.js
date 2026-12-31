(() => {
    const SVG_NS = 'http://www.w3.org/2000/svg';
    const resourceName = (typeof GetParentResourceName === 'function') ? GetParentResourceName() : 'gem_accesscontrol';

    const state = {
        building: null,
        selectedId: null,
        activeZone: 'all',
        search: '',
        zoom: 1.0,
        panX: 0,
        panY: 0,
        dragging: false,
        dragStart: null,
        baseView: { x: 0, y: 0, w: 80, h: 60 },
    };

    const el = {
        app: document.getElementById('app'),
        bldName: document.getElementById('bld-name'),
        bldSub: document.getElementById('bld-subtitle'),
        cntLocked: document.getElementById('cnt-locked'),
        cntUnlocked: document.getElementById('cnt-unlocked'),
        cntCard: document.getElementById('cnt-card'),
        zoneBar: document.getElementById('zone-bar'),
        viewport: document.getElementById('svg-viewport'),
        svg: document.getElementById('floorplan-svg'),
        tooltip: document.getElementById('map-tooltip'),
        zoomLabel: document.getElementById('zoom-label'),
        inspEmpty: document.getElementById('inspector-empty'),
        inspCard: document.getElementById('inspector-card'),
        inspZone: document.getElementById('insp-zone'),
        inspTitle: document.getElementById('insp-title'),
        inspStatus: document.getElementById('insp-status'),
        inspTags: document.getElementById('insp-tags'),
        btnToggle: document.getElementById('btn-toggle-lock'),
        btnToggleLabel: document.getElementById('btn-toggle-label'),
        modeGrid: document.getElementById('mode-grid'),
        dirList: document.getElementById('dir-list'),
        doorSearch: document.getElementById('door-search'),
        bulkScope: document.getElementById('bulk-scope'),
    };

    function postNui(endpoint, payload = {}) {
        return fetch(`https://${resourceName}/${endpoint}`, {
            method: 'POST',
            headers: { 'Content-Type': 'application/json; charset=UTF-8' },
            body: JSON.stringify(payload),
        }).catch(() => {});
    }

    function svgEl(tag, attrs = {}) {
        const node = document.createElementNS(SVG_NS, tag);
        for (const [k, v] of Object.entries(attrs)) {
            node.setAttribute(k, String(v));
        }
        return node;
    }

    function getPoints() {
        return (state.building && Array.isArray(state.building.accessPoints)) ? state.building.accessPoints : [];
    }

    function findPoint(id) {
        return getPoints().find(p => p.id === id) || null;
    }

    function worldToSvg(x, y) {
        const b = state.building.floorplan.bounds;
        // World X increases East (right); World Y increases North (up -> invert SVG Y)
        return {
            sx: x - b.minX,
            sy: b.maxY - y,
        };
    }

    function pointColors(ap) {
        if (ap.tempUnlock) {
            return { fill: '#f59e0b', bar: '#f59e0b', ring: '#fbbf24', label: 'TEMP OPEN', cls: 'is-temp' };
        }
        if (ap.mode === 'unlocked') {
            return { fill: '#22c55e', bar: '#22c55e', ring: '#22c55e', label: ap.kind === 'gate' ? 'OPEN (FREE)' : 'UNLOCKED (FREE)', cls: 'is-open' };
        }
        if (ap.locked) {
            const ring = ap.mode === 'locked' ? '#f59e0b' : '#795cf5';
            return { fill: '#ef4444', bar: '#ef4444', ring, label: ap.kind === 'gate' ? 'CLOSED' : 'LOCKED', cls: 'is-locked' };
        }
        const ring = ap.mode === 'locked' ? '#f59e0b' : '#795cf5';
        return { fill: '#22c55e', bar: '#22c55e', ring, label: ap.kind === 'gate' ? 'OPEN' : 'UNLOCKED', cls: 'is-open' };
    }

    function modeLabel(m) {
        if (m === 'locked') return 'Locked (Card)';
        if (m === 'unlocked') return 'Unlocked (Free)';
        return 'Manual';
    }

    function updateViewBox() {
        const bv = state.baseView;
        const w = bv.w / state.zoom;
        const h = bv.h / state.zoom;
        const cx = bv.x + bv.w / 2 + state.panX;
        const cy = bv.y + bv.h / 2 + state.panY;
        el.svg.setAttribute('viewBox', `${(cx - w / 2).toFixed(3)} ${(cy - h / 2).toFixed(3)} ${w.toFixed(3)} ${h.toFixed(3)}`);
        el.zoomLabel.textContent = `${Math.round(state.zoom * 100)}%`;
    }

    function resetCamera() {
        state.zoom = 1.0;
        state.panX = 0;
        state.panY = 0;
        updateViewBox();
    }

    function renderStats() {
        const pts = getPoints();
        let locked = 0, open = 0, card = 0;
        for (const p of pts) {
            if (p.locked) locked++; else open++;
            if (p.mode === 'locked') card++;
        }
        el.cntLocked.textContent = locked;
        el.cntUnlocked.textContent = open;
        el.cntCard.textContent = card;
    }

    function renderZoneTabs() {
        const zones = (state.building && state.building.zones) || [{ id: 'all', label: 'All Access' }];
        const pts = getPoints();
        el.zoneBar.innerHTML = '';

        for (const z of zones) {
            const count = z.id === 'all' ? pts.length : pts.filter(p => p.zone === z.id).length;
            const btn = document.createElement('button');
            btn.className = 'zone-tab' + (state.activeZone === z.id ? ' active' : '');
            btn.innerHTML = `<span>${z.label}</span><span class="zone-count">${count}</span>`;
            btn.addEventListener('click', () => {
                state.activeZone = z.id;
                el.bulkScope.textContent = `Scope: ${z.label}`;
                renderZoneTabs();
                renderBlueprint();
                renderDirectory();
            });
            el.zoneBar.appendChild(btn);
        }
    }

    function renderBlueprint() {
        if (!state.building || !state.building.floorplan) return;
        const fp = state.building.floorplan;
        const b = fp.bounds;
        const totalW = b.maxX - b.minX;
        const totalH = b.maxY - b.minY;
        state.baseView = { x: -1.5, y: -1.5, w: totalW + 3.0, h: totalH + 3.0 };

        el.svg.innerHTML = '';

        // 1. Subtle 2m CAD Blueprint Grid
        const gridG = svgEl('g', { class: 'bp-grid-layer' });
        for (let gx = 0; gx <= totalW; gx += 2) {
            gridG.appendChild(svgEl('line', { class: 'bp-grid', x1: gx, y1: 0, x2: gx, y2: totalH }));
        }
        for (let gy = 0; gy <= totalH; gy += 2) {
            gridG.appendChild(svgEl('line', { class: 'bp-grid', x1: 0, y1: gy, x2: totalW, y2: gy }));
        }
        el.svg.appendChild(gridG);

        // 2. Rooms & Exterior Zones
        const roomsG = svgEl('g', { class: 'bp-rooms-layer' });
        for (const r of (fp.rooms || [])) {
            const tl = worldToSvg(r.x0, r.y1);
            const br = worldToSvg(r.x1, r.y0);
            const rw = Math.max(0.5, br.sx - tl.sx);
            const rh = Math.max(0.5, br.sy - tl.sy);
            const dimmed = state.activeZone !== 'all' && r.zone && r.zone !== state.activeZone;

            const rect = svgEl('rect', {
                x: tl.sx.toFixed(2),
                y: tl.sy.toFixed(2),
                width: rw.toFixed(2),
                height: rh.toFixed(2),
                rx: r.kind === 'exterior' ? '0.6' : '0.25',
                class: `bp-room bp-room-${r.kind || 'ops'}${dimmed ? ' bp-room-dim' : ''}`,
            });
            roomsG.appendChild(rect);

            // Room label auto-fitted cleanly inside both width and height of its room box
            const byH = rh * (r.sub ? 0.20 : 0.24);
            const byW = (rw * 0.84) / Math.max(3, r.label.length * 0.64);
            const fontSize = Math.max(0.62, Math.min(1.55, byH, byW));
            const cx = tl.sx + rw / 2;
            const cy = tl.sy + rh / 2;

            // Nudge open-plan Ops label cleanly into the open lower-west floor area
            let ly = cy;
            let lx = cx;
            if (r.id === 'ops') {
                lx = tl.sx + rw * 0.34;
                ly = tl.sy + rh * 0.85;
            } else if (r.id === 'lobby') {
                lx = tl.sx + rw * 0.46;
                ly = tl.sy + rh * 0.46;
            } else if (r.id === 'ext_carpark') {
                ly = tl.sy + rh * 0.50;
            }

            const lbl = svgEl('text', {
                x: lx.toFixed(2),
                y: (r.sub ? ly - fontSize * 0.48 : ly).toFixed(2),
                'font-size': fontSize.toFixed(2),
                class: `bp-label${dimmed ? ' bp-room-dim' : ''}`,
            });
            lbl.textContent = r.label;
            roomsG.appendChild(lbl);

            if (r.sub) {
                const subSize = Math.max(0.54, Math.min(fontSize * 0.68, (rw * 0.84) / Math.max(3, r.sub.length * 0.58)));
                const sub = svgEl('text', {
                    x: lx.toFixed(2),
                    y: (ly + fontSize * 0.58).toFixed(2),
                    'font-size': subSize.toFixed(2),
                    class: `bp-sublabel${dimmed ? ' bp-room-dim' : ''}`,
                });
                sub.textContent = r.sub;
                roomsG.appendChild(sub);
            }
        }
        el.svg.appendChild(roomsG);

        // 3. Parking Bay Stripes in Car Park
        if (Array.isArray(fp.parkingBays) && fp.parkingBays.length > 0) {
            const parkG = svgEl('g');
            for (const pb of fp.parkingBays) {
                const tl = worldToSvg(pb.x0, pb.y1);
                const br = worldToSvg(pb.x1, pb.y0);
                parkG.appendChild(svgEl('rect', {
                    x: tl.sx.toFixed(2),
                    y: tl.sy.toFixed(2),
                    width: (br.sx - tl.sx).toFixed(2),
                    height: (br.sy - tl.sy).toFixed(2),
                    class: 'bp-parking',
                }));
            }
            el.svg.appendChild(parkG);
        }

        // 4. Compass Rose (top-right corner)
        const compG = svgEl('g', { transform: `translate(${(totalW - 2.6).toFixed(2)}, 2.8)`, opacity: '0.65' });
        compG.appendChild(svgEl('circle', { cx: 0, cy: 0, r: 1.75, fill: '#121218', stroke: '#ffffff24', 'stroke-width': 0.16 }));
        compG.appendChild(svgEl('polygon', { points: '0,-1.25 0.45,0.25 0,-0.05 -0.45,0.25', fill: '#795cf5' }));
        const nTxt = svgEl('text', { x: 0, y: 1.0, 'font-size': '0.9', class: 'bp-label', fill: '#aaaab6' });
        nTxt.textContent = fp.northLabel || 'N';
        compG.appendChild(nTxt);
        el.svg.appendChild(compG);

        // 5. Security Panel Location Pin (Lobby East wall)
        if (fp.panelMarker) {
            const pm = worldToSvg(fp.panelMarker.x, fp.panelMarker.y);
            const pinG = svgEl('g', { class: 'bp-panel-pin', transform: `translate(${pm.sx.toFixed(2)}, ${pm.sy.toFixed(2)})` });
            pinG.appendChild(svgEl('rect', { x: -0.65, y: -0.65, width: 1.3, height: 1.3, rx: 0.28, fill: '#795cf5', stroke: '#fff', 'stroke-width': 0.16 }));
            const pTxt = svgEl('text', { x: -1.15, y: 0.08, 'font-size': '0.68', fill: '#c4b5fd', 'text-anchor': 'end', 'font-weight': '700', 'font-family': 'Inter, sans-serif' });
            pTxt.textContent = 'PANEL';
            pinG.appendChild(pTxt);
            el.svg.appendChild(pinG);
        }

        // 6. Interactive Access Points (Doors + Car Park Vehicle Gates)
        const apG = svgEl('g', { class: 'bp-doors-layer' });
        for (const ap of getPoints()) {
            const pos = worldToSvg(ap.x, ap.y);
            const col = pointColors(ap);
            const isSel = state.selectedId === ap.id;
            const dimmed = state.activeZone !== 'all' && ap.zone !== state.activeZone;

            const g = svgEl('g', {
                class: `ap-node${isSel ? ' selected' : ''}${dimmed ? ' dimmed' : ''}`,
                'data-id': ap.id,
                transform: `translate(${pos.sx.toFixed(2)}, ${pos.sy.toFixed(2)})`,
            });

            // Door leaf / vehicle gate architectural bar
            const halfLen = ap.kind === 'gate' ? (ap.span ? ap.span * 0.48 : 2.9) : (ap.double ? 1.35 : 0.85);
            const isH = ap.orientation !== 'v';
            g.appendChild(svgEl('line', {
                x1: isH ? -halfLen : 0,
                y1: isH ? 0 : -halfLen,
                x2: isH ? halfLen : 0,
                y2: isH ? 0 : halfLen,
                stroke: col.bar,
                'stroke-width': ap.kind === 'gate' ? '0.62' : '0.45',
                'stroke-dasharray': ap.mode === 'unlocked' ? '0.5 0.4' : 'none',
                class: 'ap-bar',
            }));

            // Selection highlight halo
            const haloR = ap.kind === 'gate' ? 1.95 : 1.48;
            g.appendChild(svgEl('circle', { cx: 0, cy: 0, r: haloR, class: 'ap-ring-select' }));

            // Mode indicator outer ring
            const modeR = ap.kind === 'gate' ? 1.32 : 1.02;
            g.appendChild(svgEl('circle', {
                cx: 0,
                cy: 0,
                r: modeR,
                stroke: col.ring,
                'stroke-dasharray': ap.mode === 'manual' ? '0.55 0.35' : 'none',
                class: 'ap-mode-ring',
            }));

            // Center status dot (hollow if 'unlocked' free mode, solid otherwise)
            const dotR = ap.kind === 'gate' ? 0.92 : 0.68;
            g.appendChild(svgEl('circle', {
                cx: 0,
                cy: 0,
                r: dotR,
                fill: ap.mode === 'unlocked' ? '#101015' : col.fill,
                stroke: ap.mode === 'unlocked' ? '#22c55e' : '#0d0e13',
                'stroke-width': ap.mode === 'unlocked' ? '0.28' : '0.20',
                class: 'ap-dot',
            }));

            // Generous invisible click target
            g.appendChild(svgEl('circle', { cx: 0, cy: 0, r: ap.kind === 'gate' ? 2.4 : 1.75, class: 'ap-hit' }));

            g.addEventListener('click', (e) => {
                e.stopPropagation();
                selectPoint(ap.id);
            });

            g.addEventListener('mouseenter', (e) => showTooltip(e, ap));
            g.addEventListener('mousemove', (e) => moveTooltip(e));
            g.addEventListener('mouseleave', hideTooltip);

            apG.appendChild(g);
        }
        el.svg.appendChild(apG);

        updateViewBox();
    }

    function showTooltip(e, ap) {
        const col = pointColors(ap);
        el.tooltip.innerHTML = `<b>${ap.label}</b><span>${col.label} &middot; Mode: ${modeLabel(ap.mode)}</span>`;
        el.tooltip.hidden = false;
        moveTooltip(e);
    }

    function moveTooltip(e) {
        const rect = el.viewport.getBoundingClientRect();
        const x = Math.min(rect.width - 190, Math.max(10, e.clientX - rect.left + 14));
        const y = Math.min(rect.height - 56, Math.max(10, e.clientY - rect.top - 42));
        el.tooltip.style.left = `${x}px`;
        el.tooltip.style.top = `${y}px`;
    }

    function hideTooltip() {
        el.tooltip.hidden = true;
    }

    function selectPoint(id) {
        state.selectedId = id;
        renderInspector();
        renderBlueprint();
        renderDirectory();
    }

    function renderInspector() {
        const ap = findPoint(state.selectedId);
        if (!ap) {
            el.inspEmpty.hidden = false;
            el.inspCard.hidden = true;
            return;
        }
        el.inspEmpty.hidden = true;
        el.inspCard.hidden = false;

        const col = pointColors(ap);
        const zoneObj = (state.building.zones || []).find(z => z.id === ap.zone);
        el.inspZone.textContent = zoneObj ? zoneObj.label : (ap.zone || 'ACCESS');
        el.inspTitle.textContent = ap.label;

        el.inspStatus.textContent = col.label;
        el.inspStatus.className = `state-badge ${col.cls}`;

        // Tags
        const tags = [];
        tags.push(ap.kind === 'gate' ? 'Vehicle Gate' : (ap.double ? 'Double Door' : 'Security Door'));
        if (ap.airlock) tags.push('Airlock Interlocked');
        if (ap.mode === 'unlocked') tags.push('GI Prompt Hidden');
        if (ap.mode === 'locked') tags.push('Auto-Relock');
        el.inspTags.innerHTML = tags.map(t => `<span class="tag-chip">${t}</span>`).join('');

        // Lock / Unlock primary button
        if (ap.locked) {
            el.btnToggle.className = 'primary-toggle to-unlock';
            el.btnToggleLabel.textContent = ap.kind === 'gate' ? 'Open Vehicle Gate' : 'Unlock Door';
        } else {
            el.btnToggle.className = 'primary-toggle to-lock';
            el.btnToggleLabel.textContent = ap.kind === 'gate' ? 'Close Vehicle Gate' : 'Lock Door';
        }

        // 3-way Mode buttons
        el.modeGrid.querySelectorAll('.mode-btn').forEach(btn => {
            btn.classList.toggle('active', btn.dataset.mode === ap.mode);
        });
    }

    function renderDirectory() {
        const q = state.search.trim().toLowerCase();
        const pts = getPoints().filter(p => {
            if (state.activeZone !== 'all' && p.zone !== state.activeZone) return false;
            if (q && !p.label.toLowerCase().includes(q) && !p.id.toLowerCase().includes(q)) return false;
            return true;
        });

        el.dirList.innerHTML = '';
        for (const ap of pts) {
            const col = pointColors(ap);
            const row = document.createElement('button');
            row.className = 'dir-row' + (state.selectedId === ap.id ? ' selected' : '');
            row.innerHTML = `
                <span class="dir-dot" style="background:${col.fill}; box-shadow:0 0 6px ${col.fill}66;"></span>
                <span class="dir-name">${ap.label}</span>
                <span class="dir-mode">${ap.mode}</span>
            `;
            row.addEventListener('click', () => selectPoint(ap.id));
            el.dirList.appendChild(row);
        }
    }

    function openBuilding(bld) {
        state.building = bld;
        state.activeZone = 'all';
        state.search = '';
        el.doorSearch.value = '';
        state.selectedId = (bld.accessPoints && bld.accessPoints[0]) ? bld.accessPoints[0].id : null;

        el.bldName.textContent = bld.name || 'Building Security';
        el.bldSub.textContent = bld.subtitle || 'Access Control System';
        el.bulkScope.textContent = 'Scope: All Access';

        el.app.hidden = false;
        renderStats();
        renderZoneTabs();
        renderBlueprint();
        resetCamera();
        renderInspector();
        renderDirectory();
    }

    function closeUi() {
        el.app.hidden = true;
        hideTooltip();
        state.building = null;
        state.selectedId = null;
    }

    // Event bindings
    document.getElementById('btn-close').addEventListener('click', () => postNui('close'));
    document.getElementById('btn-zoom-in').addEventListener('click', () => {
        state.zoom = Math.min(2.8, state.zoom + 0.25);
        updateViewBox();
    });
    document.getElementById('btn-zoom-out').addEventListener('click', () => {
        state.zoom = Math.max(0.85, state.zoom - 0.25);
        updateViewBox();
    });
    document.getElementById('btn-zoom-reset').addEventListener('click', resetCamera);

    el.btnToggle.addEventListener('click', () => {
        const ap = findPoint(state.selectedId);
        if (!ap) return;
        postNui('toggleDoor', { pointId: ap.id, action: 'toggle' });
    });

    el.modeGrid.querySelectorAll('.mode-btn').forEach(btn => {
        btn.addEventListener('click', () => {
            const ap = findPoint(state.selectedId);
            if (!ap) return;
            postNui('setMode', { pointId: ap.id, mode: btn.dataset.mode });
        });
    });

    document.querySelectorAll('.bulk-btn').forEach(btn => {
        btn.addEventListener('click', () => {
            postNui('bulkAction', { bulk: btn.dataset.bulk, zone: state.activeZone });
        });
    });

    el.doorSearch.addEventListener('input', (e) => {
        state.search = e.target.value || '';
        renderDirectory();
    });

    // Wheel zoom + drag pan on floorplan viewport
    el.viewport.addEventListener('wheel', (e) => {
        e.preventDefault();
        const delta = e.deltaY < 0 ? 0.16 : -0.16;
        state.zoom = Math.max(0.85, Math.min(2.8, state.zoom + delta));
        updateViewBox();
    }, { passive: false });

    el.viewport.addEventListener('mousedown', (e) => {
        if (e.button !== 0) return;
        state.dragging = true;
        el.viewport.classList.add('dragging');
        state.dragStart = { x: e.clientX, y: e.clientY, panX: state.panX, panY: state.panY };
    });

    window.addEventListener('mousemove', (e) => {
        if (!state.dragging || !state.dragStart) return;
        const rect = el.viewport.getBoundingClientRect();
        const scaleX = (state.baseView.w / state.zoom) / Math.max(1, rect.width);
        const scaleY = (state.baseView.h / state.zoom) / Math.max(1, rect.height);
        state.panX = state.dragStart.panX - (e.clientX - state.dragStart.x) * scaleX;
        state.panY = state.dragStart.panY - (e.clientY - state.dragStart.y) * scaleY;
        updateViewBox();
    });

    window.addEventListener('mouseup', () => {
        state.dragging = false;
        state.dragStart = null;
        el.viewport.classList.remove('dragging');
    });

    window.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && !el.app.hidden) {
            postNui('close');
        }
    });

    // FiveM NUI Message Bus
    window.addEventListener('message', (e) => {
        const data = e.data || {};
        if (data.action === 'open' && data.building) {
            openBuilding(data.building);
        } else if (data.action === 'close') {
            closeUi();
        } else if (data.action === 'delta' && data.pointId && data.patch) {
            const ap = findPoint(data.pointId);
            if (ap) {
                Object.assign(ap, data.patch);
                renderStats();
                renderBlueprint();
                renderInspector();
                renderDirectory();
            }
        }
    });
})();
