%% merge_figures.m
% Merge two MATLAB figures (figure1.fig, figure2.fig) into one overlayed 5x5 figure.
%
% Target environment (per your answers):
%   - MATLAB R2020b
%   - Grids built with subplot(5,5,...)
%   - Some subplots use yyaxis (left/right Y-axes)
%
% Assumptions (not specified by you — change the knobs below if needed):
%   - Input files are named figure1.fig / figure2.fig in the current folder
%     (or pass paths as arguments: merge_figures(f1,f2,outFig,outPng)).
%   - Subplots are matched by normalized axes Position, not Children order.
%   - Figure 1 is the base (titles, labels, grids, scales, line styles kept).
%   - Figure 2 series are overlaid; lines become dashed ('--').
%   - Existing DisplayName values are kept and tagged with (figure 1)/(figure 2).
%     Empty DisplayName -> "series k (figure N)".
%   - If a grid cell exists only in one figure, that cell is kept as-is (no error).
%   - Original .fig files are opened invisible and closed without saving.
%
% How figure-2 NON-line objects are distinguished (colors are preserved):
%   - line / stairs / stem / errorbar / animatedline: LineStyle = '--'
%   - scatter: MarkerFaceColor = 'none' (open marker), slightly thicker edge
%   - bar / histogram / area / patch / surface: FaceAlpha = 0.45, edge LineStyle='--'
%     when that property exists
%   - anything else: prefer LineStyle='--', else FaceAlpha, else open MarkerFaceColor
%
% Outputs (current folder by default):
%   merged.fig, merged.png
%
% Usage:
%   merge_figures
%   merge_figures('figure1.fig','figure2.fig','merged.fig','merged.png')

function merge_figures(fig1Path, fig2Path, outFigPath, outPngPath)

%% -------------------- user-facing defaults --------------------
if nargin < 1 || isempty(fig1Path), fig1Path = 'figure1.fig'; end
if nargin < 2 || isempty(fig2Path), fig2Path = 'figure2.fig'; end
if nargin < 3 || isempty(outFigPath), outFigPath = 'merged.fig'; end
if nargin < 4 || isempty(outPngPath), outPngPath = 'merged.png'; end

% Position match tolerance in normalized figure units (subplot layouts
% are usually identical; loosen this if matching fails).
posTol = 0.04;

% Margin added around combined data when expanding axis limits (fraction).
limitPad = 0.05;

%% -------------------- open sources (read-only) --------------------
assert(exist(fig1Path,'file')==2, 'File not found: %s', fig1Path);
assert(exist(fig2Path,'file')==2, 'File not found: %s', fig2Path);

fig1 = openfig(fig1Path, 'invisible');
fig2 = openfig(fig2Path, 'invisible');
cleaner = onCleanup(@() close([fig1, fig2], 'force')); %#ok<NASGU>

%% -------------------- collect content axes --------------------
ax1List = local_getContentAxes(fig1);
ax2List = local_getContentAxes(fig2);

if isempty(ax1List)
    error('No axes found in %s', fig1Path);
end

%% -------------------- create merged figure --------------------
figM = figure('Visible', 'on', ...
    'Color', fig1.Color, ...
    'Units', fig1.Units, ...
    'Position', fig1.Position, ...
    'Name', 'merged', ...
    'NumberTitle', 'off');

% Prefer copying figure-1 axes so titles/labels/grid/scales/yyaxis come along.
% Then overlay figure-2 data objects onto the matched axes.
usedAx2 = false(size(ax2List));

for i = 1:numel(ax1List)
    ax1 = ax1List(i);
    axM = copyobj(ax1, figM);  % keeps fig1 styles + annotations on this axes

    % Drop any stray legend that might have been parented oddly
    local_deleteChildLegends(axM);

    % Tag existing (figure 1) series for the legend
    local_tagSeriesNames(axM, 1);

    % Find figure-2 axes with the same Position (not Children order)
    j = local_matchByPosition(ax1, ax2List, posTol);
    if isempty(j)
        % Missing / empty counterpart in figure 2 — keep figure 1 cell as-is
        local_expandLimits(axM, limitPad);
        local_buildLegend(axM);
        continue;
    end
    usedAx2(j) = true;
    ax2 = ax2List(j);

    % Ensure yyaxis structure can host figure-2 right-axis data if needed
    local_ensureYyaxisCompatibility(axM, ax2);

    % Overlay ALL data objects from figure 2 (multi-series friendly)
    local_overlayAxesData(axM, ax2);

    % Limits must include data from both figures (per yyaxis side)
    local_expandLimits(axM, limitPad);

    % Rebuild legend: original names + figure provenance
    local_buildLegend(axM);
end

% Axes that exist only in figure 2 (no position match in figure 1)
for j = 1:numel(ax2List)
    if usedAx2(j)
        continue;
    end
    axExtra = copyobj(ax2List(j), figM);
    local_deleteChildLegends(axExtra);
    % Treat entire cell as figure-2 content
    kids = local_dataChildren(axExtra);
    for k = 1:numel(kids)
        local_styleAsFigure2(kids(k));
    end
    local_tagSeriesNames(axExtra, 2);
    local_expandLimits(axExtra, limitPad);
    local_buildLegend(axExtra);
end

%% -------------------- save outputs (do not save fig1/fig2) --------------------
savefig(figM, outFigPath);

% exportgraphics is available in R2020a+ (you are on R2020b)
try
    exportgraphics(figM, outPngPath, 'Resolution', 200);
catch
    % Fallback for unexpected print issues
    print(figM, outPngPath, '-dpng', '-r200');
end

fprintf('Saved: %s\nSaved: %s\n', outFigPath, outPngPath);

end

%% ========================================================================
%  Local helpers
%  ========================================================================

function axList = local_getContentAxes(fig)
% Return axes used for plotting. Works for subplot and tiledlayout.
% Excludes legend/colorbar axes tags from older figures.

    axList = findall(fig, 'Type', 'axes');
    if isempty(axList)
        axList = gobjects(0);
        return;
    end

    keep = true(size(axList));
    for i = 1:numel(axList)
        tag = lower(string(axList(i).Tag));
        if tag == "legend" || tag == "colorbar" || tag == "scribeoverlay"
            keep(i) = false;
            continue;
        end
        % Skip axes that are only legend peers in unusual figure builds
        if ~isempty(axList(i).UserData) && isstruct(axList(i).UserData) ...
                && isfield(axList(i).UserData, 'LegendPeerHandle')
            % still a real axes in most cases — keep
        end
    end
    axList = axList(keep);

    % Stable order: top-left to bottom-right via Position
    if isempty(axList), return; end
    pos = zeros(numel(axList), 4);
    for i = 1:numel(axList)
        pos(i,:) = local_normPosition(axList(i));
    end
    % Sort by row (top first => larger Position(2)), then column (left first)
    [~, order] = sortrows([ -pos(:,2)-pos(:,4)/2 , pos(:,1)+pos(:,3)/2 ]);
    axList = axList(order);
end

function pos = local_normPosition(ax)
% Read Position in normalized units without leaving Units changed.
    oldUnits = ax.Units;
    c = onCleanup(@() set(ax, 'Units', oldUnits)); %#ok<NASGU>
    ax.Units = 'normalized';
    pos = ax.Position;
end

function idx = local_matchByPosition(axRef, axCandidates, tol)
% Match by axes Position, not Children order.
    if isempty(axCandidates)
        idx = [];
        return;
    end
    pref = local_normPosition(axRef);
    best = inf;
    idx = [];
    for j = 1:numel(axCandidates)
        pj = local_normPosition(axCandidates(j));
        d = norm(pref(1:4) - pj(1:4));
        if d < best
            best = d;
            idx = j;
        end
    end
    if best > tol
        idx = [];
    end
end

function local_deleteChildLegends(ax)
    legs = findall(ax, 'Type', 'legend');
    if ~isempty(legs)
        delete(legs);
    end
end

function kids = local_dataChildren(ax)
% Graphical data objects under an axes (both yyaxis sides).
    if ~isgraphics(ax)
        kids = gobjects(0);
        return;
    end
    allc = ax.Children;
    if isempty(allc)
        kids = gobjects(0);
        return;
    end
    keep = false(size(allc));
    for i = 1:numel(allc)
        keep(i) = local_isDataObject(allc(i));
    end
    kids = allc(keep);
end

function tf = local_isDataObject(h)
% True for plottable series / primitives we should overlay & legend.
    if ~isgraphics(h)
        tf = false;
        return;
    end
    t = lower(char(h.Type));
    skip = {'legend','colorbar','light','axes','polaraxes',...
            'listbox','textarrowshape','arrowshape','ellipseshape'};
    if any(strcmp(t, skip))
        tf = false;
        return;
    end
    % Keep common chart / primitive types; also keep generic patches/lines
    tf = true;
    % Exclude pure annotation text that has no data props and empty string?
    if strcmp(t, 'text')
        tf = false;
    end
end

function local_tagSeriesNames(ax, figNum)
% Prefix/suffix series names with figure provenance; keep existing names.
    kids = local_dataChildren(ax);
    % Legend lists bottom-to-top of Children in some releases; name in visual order
    for k = 1:numel(kids)
        h = kids(k);
        if ~isprop(h, 'DisplayName')
            continue;
        end
        nm = h.DisplayName;
        if isempty(strtrim(nm))
            nm = sprintf('series %d', numel(kids)-k+1);
        end
        % Avoid stacking suffixes if DisplayName already tagged
        if contains(nm, '(figure 1)') || contains(nm, '(figure 2)')
            continue;
        end
        h.DisplayName = sprintf('%s (figure %d)', nm, figNum);
    end
end

function local_ensureYyaxisCompatibility(axM, ax2)
% If figure 2 uses two Y-axes, make sure merged axes can receive right-side data.
    if numel(ax2.YAxis) < 2
        return;
    end
    if numel(axM.YAxis) < 2
        % Enabling yyaxis keeps existing children on the left axis
        yyaxis(axM, 'left');
        yyaxis(axM, 'right');
        % Copy right-axis label/scale from figure 2 when figure 1 had none
        try
            axM.YAxis(2).Label.String = ax2.YAxis(2).Label.String;
            axM.YAxis(2).Scale = ax2.YAxis(2).Scale;
            axM.YAxis(2).Color = ax2.YAxis(2).Color;
        catch
        end
        yyaxis(axM, 'left');
    end
end

function local_overlayAxesData(axM, ax2)
% Copy every data object from ax2 onto axM, preserving colors; restyle as fig2.
    kids = local_dataChildren(ax2);
    % Copy in reverse Children order so drawing order matches the source
    for k = numel(kids):-1:1
        src = kids(k);
        side = local_getYAxisSide(ax2, src);  % 'left' or 'right'

        if numel(axM.YAxis) >= 2
            yyaxis(axM, side);
        elseif strcmp(side, 'right')
            % Should be rare after ensureYyaxisCompatibility
            yyaxis(axM, 'left');
            yyaxis(axM, 'right');
        end

        hNew = copyobj(src, axM);
        local_styleAsFigure2(hNew);

        % Legend name: keep original series name, mark as figure 2
        if isprop(hNew, 'DisplayName')
            nm = src.DisplayName;
            if isempty(strtrim(nm))
                nm = sprintf('series %d', k);
            end
            if ~(contains(nm, '(figure 1)') || contains(nm, '(figure 2)'))
                hNew.DisplayName = sprintf('%s (figure 2)', nm);
            else
                hNew.DisplayName = nm;
            end
        end
    end

    % Restore left as active side for subsequent property access
    if numel(axM.YAxis) >= 2
        yyaxis(axM, 'left');
    end
end

function side = local_getYAxisSide(ax, obj)
% Which yyaxis side owns this object? ('left' default)
    side = 'left';
    if numel(ax.YAxis) < 2
        return;
    end
    % R2016b+ chart objects expose YAxisIndex (1=left, 2=right). On some
    % installs it is hidden but still readable via get().
    try
        if isprop(obj, 'YAxisIndex')
            yi = obj.YAxisIndex;
        else
            yi = get(obj, 'YAxisIndex');
        end
        if yi == 2
            side = 'right';
        else
            side = 'left';
        end
        return;
    catch
    end

    % Fallback: compare object Color to axis YColor (imperfect, last resort)
    try
        if isprop(obj, 'Color')
            c = obj.Color;
            if isnumeric(c) && numel(c) == 3
                if norm(c(:) - ax.YAxis(2).Color(:)) < norm(c(:) - ax.YAxis(1).Color(:))
                    side = 'right';
                end
            end
        end
    catch
    end
end

function local_styleAsFigure2(h)
% Distinguish figure-2 series without changing their colors.
    if ~isgraphics(h), return; end
    t = lower(char(h.Type));

    switch t
        case {'line', 'stair', 'stem', 'errorbar', 'animatedline', 'functionline', 'constantline'}
            if isprop(h, 'LineStyle') && ~strcmpi(h.LineStyle, 'none')
                h.LineStyle = '--';
            elseif isprop(h, 'LineStyle')
                % e.g. marker-only lines: still mark as dashed if a line exists
                h.LineStyle = '--';
            end

        case 'scatter'
            % Dashed lines do not apply; use open markers, keep edge color.
            if isprop(h, 'MarkerFaceColor')
                h.MarkerFaceColor = 'none';
            end
            if isprop(h, 'LineWidth')
                h.LineWidth = max(double(h.LineWidth), 1.5);
            end

        case {'bar', 'histogram', 'histogram2', 'area', 'patch', 'surface', 'bubblechart'}
            if isprop(h, 'FaceAlpha')
                try, h.FaceAlpha = 0.45; catch, end %#ok<*CTCH>
            end
            if isprop(h, 'LineStyle')
                try, h.LineStyle = '--'; catch, end
            end

        otherwise
            if isprop(h, 'LineStyle')
                try
                    if ~strcmpi(h.LineStyle, 'none')
                        h.LineStyle = '--';
                    end
                catch
                end
            end
            if isprop(h, 'FaceAlpha')
                try, h.FaceAlpha = 0.45; catch, end
            elseif isprop(h, 'MarkerFaceColor')
                try, h.MarkerFaceColor = 'none'; catch, end
            end
    end
end

function local_expandLimits(ax, pad)
% Set X/Y limits so no data from either figure is clipped.
% Respects log scales and yyaxis (limits per side).
    if numel(ax.YAxis) >= 2
        local_expandOneSide(ax, 'left', pad);
        local_expandOneSide(ax, 'right', pad);
        yyaxis(ax, 'left');
    else
        local_expandOneSide(ax, 'left', pad);
    end
end

function local_expandOneSide(ax, side, pad)
    if numel(ax.YAxis) >= 2
        yyaxis(ax, side);
        wantIdx = 1 + strcmp(side, 'right');  % left=1, right=2
    else
        wantIdx = 1;
    end

    kids = local_dataChildren(ax);
    if isempty(kids), return; end

    % Filter to this Y-axis side when yyaxis is active
    sideKids = gobjects(0);
    for i = 1:numel(kids)
        yi = 1;
        try
            if isprop(kids(i), 'YAxisIndex')
                yi = kids(i).YAxisIndex;
            else
                yi = get(kids(i), 'YAxisIndex');
            end
        catch
            yi = 1;
        end
        if numel(ax.YAxis) < 2 || yi == wantIdx
            sideKids(end+1,1) = kids(i); %#ok<AGROW>
        end
    end
    if isempty(sideKids), return; end

    [xmin, xmax, ymin, ymax, xOk, yOk] = local_dataExtents(sideKids);

    if xOk
        if strcmpi(ax.XScale, 'log')
            xmin = max(xmin, realmin);
            if xmin > 0 && xmax > 0
                ax.XLim = local_padLog(xmin, xmax, pad);
            end
        else
            ax.XLim = local_padLin(xmin, xmax, pad);
        end
    end

    if yOk
        if strcmpi(ax.YScale, 'log')
            ymin = max(ymin, realmin);
            if ymin > 0 && ymax > 0
                ax.YLim = local_padLog(ymin, ymax, pad);
            end
        else
            ax.YLim = local_padLin(ymin, ymax, pad);
        end
    end
end

function [xmin, xmax, ymin, ymax, xOk, yOk] = local_dataExtents(objs)
    xmin = inf; xmax = -inf;
    ymin = inf; ymax = -inf;
    xOk = false; yOk = false;

    for i = 1:numel(objs)
        h = objs(i);

        % Standard XData/YData chart objects (line, scatter, stairs, stem, ...)
        if isprop(h, 'XData') && isprop(h, 'YData')
            x = local_toNumeric(h.XData);
            y = local_toNumeric(h.YData);
            [xmin, xmax, xOk] = local_accum(xmin, xmax, xOk, x);
            [ymin, ymax, yOk] = local_accum(ymin, ymax, yOk, y);
        end

        % Some bar layouts expose XEndPoints
        if isprop(h, 'XEndPoints') && isprop(h, 'YData')
            x = local_toNumeric(h.XEndPoints);
            y = local_toNumeric(h.YData);
            [xmin, xmax, xOk] = local_accum(xmin, xmax, xOk, x);
            [ymin, ymax, yOk] = local_accum(ymin, ymax, yOk, y);
        end

        % Error bars
        if isprop(h, 'YNegativeDelta') && isprop(h, 'YPositiveDelta') && isprop(h, 'YData')
            y = local_toNumeric(h.YData);
            yn = local_toNumeric(h.YNegativeDelta);
            yp = local_toNumeric(h.YPositiveDelta);
            if ~isempty(y)
                if isempty(yn), yn = zeros(size(y)); end
                if isempty(yp), yp = zeros(size(y)); end
                yy = [y(:)-yn(:); y(:)+yp(:)];
                [ymin, ymax, yOk] = local_accum(ymin, ymax, yOk, yy);
            end
        end
    end
end

function x = local_toNumeric(v)
% Convert plotted data to finite numeric values when possible.
    x = [];
    if isempty(v), return; end
    if isnumeric(v) || islogical(v)
        x = double(v(:));
        x = x(isfinite(x));
        return;
    end
    if isdatetime(v) || isduration(v)
        % Leave datetime axes on auto — caller sees xOk=false
        x = [];
        return;
    end
    if iscategorical(v)
        x = [];
        return;
    end
    try
        x = double(v(:));
        x = x(isfinite(x));
    catch
        x = [];
    end
end

function [lo, hi, ok] = local_accum(lo, hi, ok, v)
    if isempty(v), return; end
    lo = min(lo, min(v));
    hi = max(hi, max(v));
    ok = true;
end

function lim = local_padLin(lo, hi, pad)
    if ~isfinite(lo) || ~isfinite(hi)
        lim = [-1 1];
        return;
    end
    if lo == hi
        span = max(1, abs(lo)*0.1);
        lim = [lo-span, hi+span];
        return;
    end
    span = hi - lo;
    lim = [lo - pad*span, hi + pad*span];
end

function lim = local_padLog(lo, hi, pad)
    if lo <= 0 || hi <= 0 || ~isfinite(lo) || ~isfinite(hi)
        lim = [1 10];
        return;
    end
    if lo == hi
        lim = [lo/1.5, hi*1.5];
        return;
    end
    llo = log10(lo); lhi = log10(hi);
    span = lhi - llo;
    lim = [10^(llo - pad*span), 10^(lhi + pad*span)];
end

function local_buildLegend(ax)
% Create/replace legend from DisplayName-bearing data objects.
    kids = local_dataChildren(ax);
    if isempty(kids)
        return;
    end

    show = gobjects(0);
    for i = numel(kids):-1:1   % reverse so legend order feels natural
        h = kids(i);
        if isprop(h, 'DisplayName') && ~isempty(strtrim(h.DisplayName))
            % Skip objects explicitly excluded from legend
            if isprop(h, 'Annotation')
                try
                    if ~isempty(h.Annotation) && isprop(h.Annotation, 'LegendInformation') ...
                            && strcmpi(h.Annotation.LegendInformation.IconDisplayStyle, 'off')
                        continue;
                    end
                catch
                end
            end
            show(end+1,1) = h; %#ok<AGROW>
        end
    end

    if isempty(show)
        return;
    end

    % Replace any existing legend on this axes
    try
        legend(ax, 'off');
    catch
    end

    names = arrayfun(@(h) char(h.DisplayName), show, 'UniformOutput', false);

    try
        legend(ax, show, names, 'Location', 'best', 'Interpreter', 'none');
    catch
        try
            legend(show, names, 'Location', 'best', 'Interpreter', 'none');
        catch
            % Extremely full subplots may fail legend placement — non-fatal
            warning('merge_figures:LegendFailed', ...
                'Could not create legend for axes at [%.3f %.3f %.3f %.3f].', ...
                ax.Position(1), ax.Position(2), ax.Position(3), ax.Position(4));
        end
    end
end
