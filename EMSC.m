classdef EMSC < matlab.apps.AppBase
%EMSC Interactive Extended Multiplicative Signal Correction GUI.
%
%   EMSC corrects multiplicative scatter effects and additive baseline
%   variations in spectral data. For each row, the spectrum is modeled as a
%   scaled reference spectrum combined with a polynomial baseline. The fitted
%   baseline is subtracted, and the result is divided by the fitted reference
%   coefficient.
%
%   The EMSC app provides controls for selecting the reference spectrum and
%   polynomial order, previewing the correction in a plot, applying the
%   correction to all spectra, and exporting the corrected data.
%
%
%   USAGE:
%       app = EMSC();
%       app = EMSC(spectra);
%       app = EMSC(struct('data', spectra, 'wavelength', wavelength));
%
%   INPUTS:
%       spectra     Numeric, real, finite matrix [nSamples x nChannels].
%       input       Scalar struct with a data/spectra field and optional
%                   wavelength/wavelengths and reference/customReference
%                   fields.
%
%   INPUT AND OUTPUT COMMANDS:
%       app.setInputData(input)  Load a numeric matrix or input struct.
%       app.getData()            Return the corrected result after Apply.
%       delete(app)               Close the application safely.
%
%   EXAMPLE:
%       EMSC_test
%       input.data = spectra;
%       input.wavelength = wavelength;
%       input.reference = reference;
%       app = EMSC(input);
%       % Select the custom reference and polynomial order in the GUI.
%       % After Apply, result = app.getData();
%
%   USE THE CALCULATION WITHOUT THE WINDOW:
%       corrector = EMSCCorrector();
%       [corrected, diagnostics] = corrector.correct( ...
%           spectra, reference, 2, wavelength);
%
%   ALGORITHM:
%       y = b*r + c0 + c1*x + ... + cp*x^p + residual
%       corrected = (y - (c0 + c1*x + ... + cp*x^p)) / b
%   The scaled x-axis is used to improve conditioning. Polynomial orders 0
%   through 6 are supported. Mean, median, and custom references are valid.
%
%   SEE ALSO: EMSCCorrector, EMSCDataValidator
%
%   REFERENCES:
%       Martens, H. and Stark, E. (1991). Extended multiplicative signal
%       correction and spectral interference subtraction. Journal of
%       Pharmaceutical and Biomedical Analysis, 9(8), 625-635.
%
%   Author: Lovelace's Square
%   Affiliation: Lovelace's Square
%   Date Created: 2026-07-20
%   License: MIT
%   Version: v 1.0

    properties (Access = public)
        UIFigure        matlab.ui.Figure
        HTMLComponent   matlab.ui.control.HTML
    end

    properties (Access = private)
        Corrector
        Validator

        InputData = []
        ProcessedData = []
        CustomReference double = []
        CustomReferenceName char = ''
        LoadedVarName char = ''
        DataLoaded logical = false

        UIReady logical = false
        PendingMessages cell = {}
        ResponseHistory cell = {}
        ResponseCounter double = 0
        ResponseHistoryLimit double = 80

        IsClosed logical = false
        IsWaiting logical = false
        NextClicked logical = false

        DefaultPolyOrder double = 2
        SelectedSampleIndex double = 1
        MaxAutomaticPlotElements double = 500000
        MaxPreviewPlotElements double = 300000
        MaxPlotRows double = 500
        MaxPlotChannels double = 5000
        MaxPlotBytes double = 64 * 1024^2
    end

    methods (Access = public)
        function app = EMSC(inputData)
            createComponents(app);
            initializeBusinessLogic(app);
            registerApp(app, app.UIFigure);
            runStartupFcn(app, @startupFcn);

            if nargin >= 1 && ~isempty(inputData)
                try
                    setInputData(app, inputData);
                catch ME
                    warning('EMSC:InputError', 'Could not load input data: %s', ME.message);
                end
            end

            if nargout == 0
                clear app
            end
        end

        function delete(app)
            % DELETE Close the EMSC window and release UI resources.
            app.IsClosed = true;
            if ~isempty(app.UIFigure) && isvalid(app.UIFigure)
                delete(app.UIFigure);
            end
        end
    end

    methods (Access = private)
        function createComponents(app)
            screenSize = get(0, 'ScreenSize');
            figureWidth = min(1400, round(screenSize(3) * 0.8));
            figureHeight = min(900, round(screenSize(4) * 0.85));

            app.UIFigure = uifigure('Visible', 'off');
            app.UIFigure.Position = [100 100 figureWidth figureHeight];
            app.UIFigure.Name = 'EMSC GUI - Scatter Correction';
            app.UIFigure.Color = [0.91 0.92 0.93];
            app.UIFigure.AutoResizeChildren = 'off';
            app.UIFigure.CloseRequestFcn = createCallbackFcn(app, @closeRequest, true);
            app.UIFigure.SizeChangedFcn = createCallbackFcn(app, @figureSizeChanged, true);

            modulePath = fileparts(mfilename('fullpath'));
            app.HTMLComponent = uihtml(app.UIFigure);
            app.HTMLComponent.Position = [1 1 figureWidth figureHeight];
            app.HTMLComponent.HTMLSource = fullfile(modulePath, 'ui', 'emsc_ui.html');
            app.HTMLComponent.DataChangedFcn = createCallbackFcn(app, @HTMLDataChanged, true);
            app.UIFigure.Visible = 'on';
        end

        function initializeBusinessLogic(app)
            modulePath = fileparts(mfilename('fullpath'));
            addpath(fullfile(modulePath, 'business_logic'));
            app.Corrector = EMSCCorrector();
            app.Validator = EMSCDataValidator();
        end

        function startupFcn(app)
            movegui(app.UIFigure, 'center');
            sendResponse(app, 'ready', struct('message', 'Ready. Load data to begin.'));
        end

        function figureSizeChanged(app, ~)
            if isempty(app.UIFigure) || ~isvalid(app.UIFigure)
                return;
            end
            position = app.UIFigure.Position;
            if ~isempty(app.HTMLComponent) && isvalid(app.HTMLComponent)
                app.HTMLComponent.Position = [1 1 position(3) position(4)];
            end
        end

        function closeRequest(app, ~)
            app.IsClosed = true;
            if app.IsWaiting
                try
                    uiresume(app.UIFigure);
                catch
                end
            end
            delete(app);
        end
    end

    % -----------------------------------------------------------------
    % uihtml action dispatcher
    % -----------------------------------------------------------------
    methods (Access = private)
        function HTMLDataChanged(app, ~)
            data = app.HTMLComponent.Data;
            if isempty(data) || ~isstruct(data) || ~isfield(data, 'action')
                return;
            end
            if isfield(data, 'source') && strcmp(char(string(data.source)), 'matlab')
                return;
            end

            action = char(string(data.action));
            switch action
                case {'uiReady', 'ui_ready'}
                    handleUIReady(app);
                case {'ack', 'acknowledge'}
                    handleAcknowledge(app, data);
                case {'loadData', 'load_data'}
                    handleLoadData(app);
                case {'loadVariable', 'load_variable'}
                    handleLoadVariable(app, data);
                case {'selectReference', 'select_reference'}
                    handleSelectReference(app);
                case {'loadReferenceVariable', 'load_reference_variable'}
                    handleLoadReferenceVariable(app, data);
                case {'invalidateResult', 'invalidate_result'}
                    handleInvalidateResult(app);
                case 'preview'
                    handlePreview(app, data);
                case 'apply'
                    handleApply(app, data);
                case {'prepareExport', 'export'}
                    handlePrepareExport(app);
                case {'doExport', 'do_export'}
                    handleDoExport(app, data);
                case {'plotOption', 'plot_option'}
                    handlePlotOption(app, data);
                case 'next'
                    handleNext(app);
                otherwise
                    sendError(app, sprintf('Unknown UI action: %s', action));
            end
        end

        function handleUIReady(app)
            app.UIReady = true;
            for index = 1:numel(app.PendingMessages)
                appendHistory(app, app.PendingMessages{index});
            end
            app.PendingMessages = {};
            emitResponseEnvelope(app);
        end

        function handleAcknowledge(app, actionData)
            acknowledgedId = floor(safeDouble(app, actionData, 'messageId', 0));
            if acknowledgedId < 1 || isempty(app.ResponseHistory)
                return;
            end
            keep = cellfun(@(message) message.id > acknowledgedId, app.ResponseHistory);
            if all(keep)
                return;
            end
            app.ResponseHistory = app.ResponseHistory(keep);
            if ~isempty(app.ResponseHistory)
                emitResponseEnvelope(app);
            end
        end

        function handleLoadData(app)
            try
                matrices = collectWorkspaceMatrices(app);
                vectors = collectWorkspaceVectors(app, []);
                if isempty(matrices)
                    sendError(app, 'No compatible spectral matrices or structs were found in the workspace.');
                    return;
                end
                payload = struct('variables', {matrices}, 'vectors', {vectors});
                sendResponse(app, 'showVarList', payload);
            catch ME
                sendError(app, ['Could not inspect the workspace: ' ME.message]);
            end
        end

        function handleLoadVariable(app, actionData)
            if ~isfield(actionData, 'varName')
                sendError(app, 'Select a spectral matrix first.');
                return;
            end

            variableName = strtrim(char(string(actionData.varName)));
            if ~isvarname(variableName) || ~workspaceVariableExists(app, variableName)
                sendError(app, sprintf('Workspace variable "%s" is not available.', variableName));
                return;
            end

            sendResponse(app, 'progress', struct('title', 'Loading data...', 'percent', 10));
            drawnow limitrate;

            try
                raw = evalin('base', variableName);
                xAxis = getSelectedWorkspaceVector(app, actionData, 'xAxisVar');
                customReference = getSelectedWorkspaceVector(app, actionData, 'customReferenceVar');
                customName = selectedVariableName(app, actionData, 'customReferenceVar');
                normalized = normalizeInput(app, raw, variableName, xAxis, customReference, customName);
                loadDataIntoState(app, normalized);

                sendResponse(app, 'progress', struct('title', 'Preparing preview...', 'percent', 65));
                drawnow limitrate;
                payload = buildDataLoadedPayload(app, sprintf('Loaded "%s".', variableName));
                sendResponse(app, 'dataLoaded', payload);
            catch ME
                sendError(app, ME.message);
            end
        end

        function handleSelectReference(app)
            if ~app.DataLoaded
                sendError(app, 'Load spectral data before selecting a custom reference.');
                return;
            end
            vectors = collectWorkspaceVectors(app, size(app.InputData.spectra, 2));
            if isempty(vectors)
                sendError(app, sprintf('No workspace vector has the required length of %d.', ...
                    size(app.InputData.spectra, 2)));
                return;
            end
            sendResponse(app, 'showReferenceList', struct('vectors', {vectors}));
        end

        function handleLoadReferenceVariable(app, actionData)
            if ~app.DataLoaded || ~isfield(actionData, 'varName')
                sendError(app, 'Load data and select a reference vector first.');
                return;
            end

            variableName = strtrim(char(string(actionData.varName)));
            if ~isvarname(variableName) || ~workspaceVariableExists(app, variableName)
                sendError(app, sprintf('Workspace variable "%s" is not available.', variableName));
                return;
            end

            try
                reference = evalin('base', variableName);
                [valid, message] = app.Validator.validateReference( ...
                    reference, size(app.InputData.spectra, 2));
                if ~valid
                    sendError(app, message);
                    return;
                end
                app.CustomReference = double(reference(:).');
                app.CustomReferenceName = variableName;
                app.InputData.customReference = app.CustomReference;
                app.InputData.customReferenceName = variableName;
                app.ProcessedData = [];
                app.NextClicked = false;

                payload = struct();
                payload.name = variableName;
                payload.reference = app.CustomReference;
                payload.message = sprintf('Custom reference "%s" selected.', variableName);
                sendResponse(app, 'referenceLoaded', payload);
            catch ME
                sendError(app, ['Could not load the custom reference: ' ME.message]);
            end
        end

        function handleInvalidateResult(app)
            app.ProcessedData = [];
            app.NextClicked = false;
        end

        function handlePreview(app, actionData)
            if ~app.DataLoaded
                sendError(app, 'Load data before previewing EMSC.');
                return;
            end

            app.ProcessedData = [];
            app.NextClicked = false;
            try
                [referenceType, polyOrder] = readParameters(app, actionData);
                reference = resolveReference(app, referenceType);
                spectra = app.InputData.spectra;
                wavelength = app.InputData.wavelengths;
                corrected = app.Corrector.correct(spectra, reference, polyOrder, wavelength);
                sampleIndex = round(safeDouble(app, actionData, 'sampleIndex', app.SelectedSampleIndex));
                sampleIndex = max(1, min(size(spectra, 1), sampleIndex));
                app.SelectedSampleIndex = sampleIndex;
                plotColumns = plotColumnIndices(app, size(spectra, 2));

                payload = struct();
                payload.wavelengths = wavelength(plotColumns);
                payload.original = spectra(sampleIndex, plotColumns);
                payload.corrected = corrected(sampleIndex, plotColumns);
                payload.reference = reference(plotColumns);
                payload.nSamples = size(spectra, 1);
                payload.nWavelengths = size(spectra, 2);
                payload.sampleIndex = sampleIndex;
                payload.referenceType = referenceType;
                payload.polyOrder = polyOrder;
                payload.message = sprintf('Preview updated for sample %d: %s reference, polynomial order %d.', ...
                    sampleIndex, referenceType, polyOrder);

                if numel(spectra) <= app.MaxPreviewPlotElements && ...
                        size(spectra, 1) <= app.MaxPlotRows && ...
                        size(spectra, 2) <= app.MaxPlotChannels
                    payload.allSpectra = serializeRows(app, spectra);
                else
                    payload.allSpectraOmitted = true;
                end
                sendResponse(app, 'previewUpdated', payload);
            catch ME
                sendError(app, ['Preview failed: ' ME.message]);
            end
        end

        function handleApply(app, actionData)
            if ~app.DataLoaded
                sendError(app, 'Load data before applying EMSC.');
                return;
            end

            app.ProcessedData = [];
            app.NextClicked = false;
            try
                [referenceType, polyOrder] = readParameters(app, actionData);
                reference = resolveReference(app, referenceType);
                spectra = app.InputData.spectra;
                wavelength = app.InputData.wavelengths;

                sendResponse(app, 'progress', struct('title', 'Fitting EMSC model...', 'percent', 15));
                drawnow limitrate;
                [corrected, diagnostics] = app.Corrector.correct( ...
                    spectra, reference, polyOrder, wavelength);
                sendResponse(app, 'progress', struct('title', 'Preparing corrected data...', 'percent', 75));
                drawnow limitrate;

                output = buildOutput(app, corrected, reference, referenceType, polyOrder, diagnostics);
                app.ProcessedData = output;
                payload = buildCorrectionPayload(app, corrected, reference, referenceType, polyOrder);
                sendResponse(app, 'correctionApplied', payload);
            catch ME
                sendError(app, ['EMSC correction failed: ' ME.message]);
            end
        end

        function handlePrepareExport(app)
            if isempty(app.ProcessedData)
                sendError(app, 'Apply EMSC before exporting data.');
                return;
            end
            existingNames = evalin('base', 'who');
            suggestedName = suggestName(app, existingNames, 'emscCorrectedData');
            sendResponse(app, 'showExportDialog', struct('suggestedName', suggestedName));
        end

        function handleDoExport(app, actionData)
            if isempty(app.ProcessedData)
                sendError(app, 'No corrected data is available for export.');
                return;
            end

            variableName = 'emscCorrectedData';
            if isfield(actionData, 'varName')
                variableName = strtrim(char(string(actionData.varName)));
            end
            if ~isvarname(variableName)
                sendError(app, sprintf('"%s" is not a valid MATLAB variable name.', variableName));
                return;
            end

            allowOverwrite = safeLogical(app, actionData, 'allowOverwrite', false);
            if workspaceVariableExists(app, variableName) && ~allowOverwrite
                sendError(app, sprintf('Workspace variable "%s" already exists. Enable overwrite or choose another name.', ...
                    variableName));
                return;
            end

            try
                assignin('base', variableName, app.ProcessedData);
                payload = struct();
                payload.varName = variableName;
                payload.message = sprintf('Exported corrected data as "%s".', variableName);
                sendResponse(app, 'exportCompleted', payload);
            catch ME
                sendError(app, ['Export failed: ' ME.message]);
            end
        end

        function handlePlotOption(app, actionData)
            if isempty(app.ProcessedData)
                sendError(app, 'Apply EMSC before changing the result plot.');
                return;
            end

            mode = 'mean';
            if isfield(actionData, 'mode')
                mode = lower(strtrim(char(string(actionData.mode))));
            end
            spectra = app.ProcessedData.spectra;
            wavelength = app.ProcessedData.wavelengths;
            [nSamples, nChannels] = size(spectra);

            switch mode
                case 'none'
                    sendResponse(app, 'plotDisabled', struct('message', 'Result plot hidden.'));
                    return;
                case 'mean'
                    rowIndices = [];
                    plotSpectra = mean(spectra, 1);
                case 'all'
                    rowIndices = 1:nSamples;
                    plotSpectra = spectra;
                    if estimateSerializedBytes(app, numel(plotSpectra)) > app.MaxPlotBytes
                        sendError(app, 'Showing every spectrum would exceed the 64 MB plot payload limit. Use a sampled mode.');
                        return;
                    end
                case 'every'
                    requestedStep = max(1, round(safeDouble(app, actionData, 'step', 10)));
                    step = max(requestedStep, ceil(nSamples / app.MaxPlotRows));
                    rowIndices = unique([1:step:nSamples, nSamples]);
                    plotSpectra = spectra(rowIndices, :);
                otherwise
                    sendError(app, sprintf('Unknown plot mode: %s', mode));
                    return;
            end

            columnStep = max(1, ceil(nChannels / app.MaxPlotChannels));
            if estimateSerializedBytes(app, numel(plotSpectra(:, 1:columnStep:end))) > app.MaxPlotBytes
                requiredStep = ceil(estimateSerializedBytes(app, numel(plotSpectra)) / app.MaxPlotBytes);
                columnStep = max(columnStep, requiredStep);
            end
            columnIndices = unique([1:columnStep:nChannels, nChannels]);
            plotSpectra = plotSpectra(:, columnIndices);
            plotWavelength = wavelength(columnIndices);

            if strcmp(mode, 'mean')
                note = sprintf('Showing the corrected mean (%d spectra).', nSamples);
            elseif strcmp(mode, 'all')
                note = sprintf('Showing all %d corrected spectra.', nSamples);
            else
                note = sprintf('Showing %d of %d corrected spectra.', numel(rowIndices), nSamples);
            end
            if columnStep > 1
                note = sprintf('%s Channels sampled every %d points.', note, columnStep);
            end

            payload = struct();
            payload.spectra = serializeRows(app, plotSpectra);
            payload.wavelengths = plotWavelength;
            payload.mode = mode;
            payload.message = note;
            sendResponse(app, 'plotData', payload);
        end

        function handleNext(app)
            if isempty(app.ProcessedData)
                sendError(app, 'Apply EMSC before continuing.');
                return;
            end
            app.NextClicked = true;
            if app.IsWaiting
                try
                    uiresume(app.UIFigure);
                catch
                end
            end
            sendResponse(app, 'statusUpdate', struct('type', 'success', 'message', 'Continuing with corrected data.'));
        end
    end

    % -----------------------------------------------------------------
    % Bridge and payload helpers
    % -----------------------------------------------------------------
    methods (Access = private)
        function sendResponse(app, responseType, payload)
            if app.IsClosed
                return;
            end
            app.ResponseCounter = app.ResponseCounter + 1;
            message = struct('id', app.ResponseCounter, ...
                'response', responseType, 'payload', payload);
            if app.UIReady
                appendHistory(app, message);
                emitResponseEnvelope(app);
            else
                app.PendingMessages{end + 1} = message;
            end
        end

        function appendHistory(app, message)
            app.ResponseHistory{end + 1} = message;
            overflow = numel(app.ResponseHistory) - app.ResponseHistoryLimit;
            if overflow > 0
                app.ResponseHistory(1:overflow) = [];
            end
        end

        function emitResponseEnvelope(app)
            if ~app.UIReady || isempty(app.HTMLComponent) || ~isvalid(app.HTMLComponent)
                return;
            end
            payload = struct();
            payload.messages = app.ResponseHistory;
            envelope = struct('response', 'batch', 'payload', payload, ...
                'source', 'matlab', 'timestamp', app.ResponseCounter);
            app.HTMLComponent.Data = envelope;
        end

        function sendError(app, message)
            sendResponse(app, 'error', struct('message', message));
        end

        function rows = serializeRows(~, matrix)
            rows = cell(1, size(matrix, 1));
            for row = 1:size(matrix, 1)
                rows{row} = double(matrix(row, :));
            end
        end
    end

    % -----------------------------------------------------------------
    % Data normalization and processing helpers
    % -----------------------------------------------------------------
    methods (Access = private)
        function normalized = normalizeInput(app, raw, sourceName, xOverride, referenceOverride, referenceName)
            if nargin < 4, xOverride = []; end
            if nargin < 5, referenceOverride = []; end
            if nargin < 6, referenceName = ''; end

            metadata = [];
            sampleNames = [];
            if isnumeric(raw)
                spectra = raw;
                wavelength = [];
                embeddedReference = [];
                embeddedReferenceName = '';
            elseif isstruct(raw) && isscalar(raw)
                spectra = resolveDataAliases(app, raw);
                wavelength = resolveWavelengthAliases(app, raw);
                embeddedReference = resolveReferenceAliases(app, raw);
                embeddedReferenceName = '';
                if isfield(raw, 'customReferenceName')
                    embeddedReferenceName = char(string(raw.customReferenceName));
                end
                if isfield(raw, 'metadata'), metadata = raw.metadata; end
                if isfield(raw, 'sampleNames'), sampleNames = raw.sampleNames; end
                if isfield(raw, 'varName') && ~isempty(raw.varName)
                    sourceName = char(string(raw.varName));
                end
            else
                error('EMSC:InvalidInput', ...
                    'Input must be a numeric matrix or a scalar struct with data/spectra.');
            end

            if isvector(spectra)
                spectra = spectra(:).';
            end
            [valid, message] = app.Validator.validateData(spectra);
            if ~valid, error('EMSC:InvalidData', '%s', message); end
            spectra = double(spectra);
            nChannels = size(spectra, 2);

            if ~isempty(xOverride)
                wavelength = xOverride;
            elseif isempty(wavelength)
                wavelength = 1:nChannels;
            end
            [valid, message] = app.Validator.validateWavelength(wavelength, nChannels);
            if ~valid, error('EMSC:InvalidWavelength', '%s', message); end
            wavelength = double(wavelength(:).');

            customReference = embeddedReference;
            customReferenceName = embeddedReferenceName;
            if ~isempty(referenceOverride)
                customReference = referenceOverride;
                customReferenceName = referenceName;
            elseif ~isempty(referenceName) && isempty(customReferenceName)
                customReferenceName = referenceName;
            end
            if ~isempty(customReference)
                [valid, message] = app.Validator.validateReference(customReference, nChannels);
                if ~valid, error('EMSC:InvalidReference', '%s', message); end
                customReference = double(customReference(:).');
                if isempty(customReferenceName), customReferenceName = 'Input reference'; end
            end

            normalized = struct();
            normalized.spectra = spectra;
            normalized.wavelengths = wavelength;
            normalized.varName = char(sourceName);
            normalized.customReference = customReference;
            normalized.customReferenceName = customReferenceName;
            if ~isempty(metadata), normalized.metadata = metadata; end
            if ~isempty(sampleNames), normalized.sampleNames = sampleNames; end
        end

        function spectra = resolveDataAliases(~, raw)
            hasData = isfield(raw, 'data') && ~isempty(raw.data);
            hasSpectra = isfield(raw, 'spectra') && ~isempty(raw.spectra);
            if hasData && hasSpectra && ~isequaln(raw.data, raw.spectra)
                error('EMSC:ConflictingAliases', ...
                    'Struct fields data and spectra contain different values.');
            elseif hasData
                spectra = raw.data;
            elseif hasSpectra
                spectra = raw.spectra;
            else
                error('EMSC:MissingData', 'Input struct must contain data or spectra.');
            end
        end

        function wavelength = resolveWavelengthAliases(~, raw)
            hasWavelength = isfield(raw, 'wavelength') && ~isempty(raw.wavelength);
            hasWavelengths = isfield(raw, 'wavelengths') && ~isempty(raw.wavelengths);
            if hasWavelength && hasWavelengths && ...
                    ~isequaln(raw.wavelength(:), raw.wavelengths(:))
                error('EMSC:ConflictingAliases', ...
                    'Struct fields wavelength and wavelengths contain different values.');
            elseif hasWavelength
                wavelength = raw.wavelength;
            elseif hasWavelengths
                wavelength = raw.wavelengths;
            else
                wavelength = [];
            end
        end

        function reference = resolveReferenceAliases(~, raw)
            hasCustom = isfield(raw, 'customReference') && ~isempty(raw.customReference);
            hasReference = isfield(raw, 'reference') && ~isempty(raw.reference);
            if hasCustom && hasReference && ...
                    ~isequaln(raw.customReference(:), raw.reference(:))
                error('EMSC:ConflictingAliases', ...
                    'Struct fields customReference and reference contain different values.');
            elseif hasCustom
                reference = raw.customReference;
            elseif hasReference
                reference = raw.reference;
            else
                reference = [];
            end
        end

        function loadDataIntoState(app, normalized)
            app.InputData = normalized;
            app.ProcessedData = [];
            app.LoadedVarName = normalized.varName;
            app.CustomReference = normalized.customReference;
            app.CustomReferenceName = normalized.customReferenceName;
            app.DataLoaded = true;
            app.SelectedSampleIndex = 1;
            app.NextClicked = false;
        end

        function payload = buildDataLoadedPayload(app, message)
            spectra = app.InputData.spectra;
            wavelength = app.InputData.wavelengths;
            reference = mean(spectra, 1);
            plotColumns = plotColumnIndices(app, size(spectra, 2));
            payload = struct();
            payload.message = message;
            payload.varName = app.LoadedVarName;
            payload.nSamples = size(spectra, 1);
            payload.nWavelengths = size(spectra, 2);
            payload.wavelengths = wavelength(plotColumns);
            payload.original = spectra(1, plotColumns);
            payload.reference = reference(plotColumns);
            payload.polyOrder = app.DefaultPolyOrder;
            payload.hasCustomReference = ~isempty(app.CustomReference);
            payload.customReferenceName = app.CustomReferenceName;

            try
                preview = app.Corrector.correct( ...
                    spectra, reference, app.DefaultPolyOrder, wavelength);
                payload.corrected = preview(1, plotColumns);
                payload.sampleIndex = 1;
            catch ME
                payload.corrected = [];
                payload.previewError = ME.message;
            end
            if numel(spectra) <= app.MaxPreviewPlotElements && ...
                    size(spectra, 1) <= app.MaxPlotRows && ...
                    size(spectra, 2) <= app.MaxPlotChannels
                payload.allSpectra = serializeRows(app, spectra);
            else
                payload.allSpectraOmitted = true;
            end
        end

        function payload = buildCorrectionPayload(app, corrected, reference, referenceType, polyOrder)
            [nSamples, nChannels] = size(corrected);
            tooLarge = numel(corrected) > app.MaxAutomaticPlotElements || ...
                nSamples > app.MaxPlotRows || nChannels > app.MaxPlotChannels;
            payload = struct();
            payload.nSamples = nSamples;
            payload.nWavelengths = nChannels;
            payload.referenceType = referenceType;
            payload.polyOrder = polyOrder;
            payload.tooLarge = tooLarge;
            payload.message = sprintf('EMSC applied to %d spectra using a %s reference and polynomial order %d.', ...
                nSamples, referenceType, polyOrder);

            if tooLarge
                plotColumns = plotColumnIndices(app, nChannels);
                correctedMean = mean(corrected, 1);
                originalMean = mean(app.InputData.spectra, 1);
                payload.wavelengths = app.InputData.wavelengths(plotColumns);
                payload.meanOriginal = originalMean(plotColumns);
                payload.meanCorrected = correctedMean(plotColumns);
                payload.reference = reference(plotColumns);
                payload.spectra = serializeRows(app, correctedMean(plotColumns));
                payload.plotMode = 'mean';
            else
                payload.wavelengths = app.InputData.wavelengths;
                payload.meanOriginal = mean(app.InputData.spectra, 1);
                payload.meanCorrected = mean(corrected, 1);
                payload.reference = reference;
                payload.spectra = serializeRows(app, corrected);
                payload.plotMode = 'all';
            end
        end

        function output = buildOutput(app, corrected, reference, referenceType, polyOrder, diagnostics)
            output = struct();
            output.data = corrected;
            output.spectra = corrected;
            output.wavelength = app.InputData.wavelengths;
            output.wavelengths = app.InputData.wavelengths;
            output.reference = reference;
            output.multiplicativeCoefficients = diagnostics.multiplicativeCoefficients;
            output.nuisanceCoefficients = diagnostics.nuisanceCoefficients;
            output.metadata = struct();
            output.metadata.method = 'EMSC';
            output.metadata.referenceType = referenceType;
            output.metadata.polynomialOrder = polyOrder;
            output.metadata.sourceVariable = app.LoadedVarName;
            output.metadata.applied = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss Z'));
            output.metadata.designRank = diagnostics.designRank;
            output.metadata.designTerms = diagnostics.designTerms;
            output.metadata.conditionEstimate = diagnostics.conditionEstimate;
            if isfield(app.InputData, 'metadata')
                output.metadata.originalMetadata = app.InputData.metadata;
            end
            if isfield(app.InputData, 'sampleNames')
                output.sampleNames = app.InputData.sampleNames;
            end
        end

        function [referenceType, polyOrder] = readParameters(app, actionData)
            referenceType = 'mean';
            if isfield(actionData, 'refType')
                referenceType = lower(strtrim(char(string(actionData.refType))));
            end
            if ~ismember(referenceType, {'mean', 'median', 'custom'})
                error('EMSC:InvalidReferenceType', 'Reference type must be mean, median, or custom.');
            end

            polyOrder = safeDouble(app, actionData, 'polyOrder', app.DefaultPolyOrder);
            [valid, message] = app.Validator.validatePolyOrder( ...
                polyOrder, size(app.InputData.spectra, 2));
            if ~valid, error('EMSC:InvalidPolyOrder', '%s', message); end
        end

        function reference = resolveReference(app, referenceType)
            switch referenceType
                case 'mean'
                    reference = mean(app.InputData.spectra, 1);
                case 'median'
                    reference = median(app.InputData.spectra, 1);
                case 'custom'
                    if isempty(app.CustomReference)
                        error('EMSC:MissingCustomReference', ...
                            'Select a custom reference vector from the workspace first.');
                    end
                    reference = app.CustomReference;
            end
        end
    end

    % -----------------------------------------------------------------
    % Workspace and scalar helpers
    % -----------------------------------------------------------------
    methods (Access = private)
        function matrices = collectWorkspaceMatrices(app)
            variables = evalin('base', 'whos');
            matrices = cell(1, numel(variables));
            matrixCount = 0;
            numericClasses = {'double', 'single', 'int8', 'int16', 'int32', ...
                'int64', 'uint8', 'uint16', 'uint32', 'uint64'};
            for index = 1:numel(variables)
                variable = variables(index);
                if variable.global, continue; end
                if ismember(variable.class, numericClasses) && numel(variable.size) == 2
                    if min(variable.size) < 1 || variable.size(2) < 4
                        continue;
                    end
                    matrixCount = matrixCount + 1;
                    matrices{matrixCount} = struct('name', variable.name, ...
                        'rows', variable.size(1), 'cols', variable.size(2), ...
                        'size', sprintf('%d x %d', variable.size(1), variable.size(2)), ...
                        'kind', 'matrix');
                elseif strcmp(variable.class, 'struct')
                    try
                        raw = evalin('base', variable.name);
                        spectra = resolveDataAliases(app, raw);
                        if isnumeric(spectra) && ismatrix(spectra) && ~isempty(spectra)
                            if isvector(spectra), dimensions = [1 numel(spectra)]; else, dimensions = size(spectra); end
                            if dimensions(2) >= 4
                                matrixCount = matrixCount + 1;
                                matrices{matrixCount} = struct('name', variable.name, ...
                                    'rows', dimensions(1), 'cols', dimensions(2), ...
                                    'size', sprintf('%d x %d (struct)', dimensions(1), dimensions(2)), ...
                                    'kind', 'struct');
                            end
                        end
                    catch
                    end
                end
            end
            matrices = matrices(1:matrixCount);
        end

        function vectors = collectWorkspaceVectors(~, requiredLength)
            variables = evalin('base', 'whos');
            vectors = cell(1, numel(variables));
            vectorCount = 0;
            numericClasses = {'double', 'single', 'int8', 'int16', 'int32', ...
                'int64', 'uint8', 'uint16', 'uint32', 'uint64'};
            for index = 1:numel(variables)
                variable = variables(index);
                if variable.global || ~ismember(variable.class, numericClasses) || ...
                        numel(variable.size) ~= 2 || ~any(variable.size == 1)
                    continue;
                end
                vectorLength = max(variable.size);
                if vectorLength < 2 || (~isempty(requiredLength) && vectorLength ~= requiredLength)
                    continue;
                end
                vectorCount = vectorCount + 1;
                vectors{vectorCount} = struct('name', variable.name, ...
                    'length', vectorLength, 'size', sprintf('%d values', vectorLength));
            end
            vectors = vectors(1:vectorCount);
        end

        function value = getSelectedWorkspaceVector(app, actionData, fieldName)
            value = [];
            variableName = selectedVariableName(app, actionData, fieldName);
            if isempty(variableName), return; end
            if ~isvarname(variableName) || ~workspaceVariableExists(app, variableName)
                error('EMSC:MissingWorkspaceVector', ...
                    'Workspace vector "%s" is not available.', variableName);
            end
            value = evalin('base', variableName);
        end

        function variableName = selectedVariableName(~, actionData, fieldName)
            variableName = '';
            if isfield(actionData, fieldName) && ~isempty(actionData.(fieldName))
                variableName = strtrim(char(string(actionData.(fieldName))));
            end
        end

        function exists = workspaceVariableExists(~, variableName)
            exists = evalin('base', sprintf('exist(''%s'', ''var'') == 1', variableName));
        end

        function value = safeDouble(~, data, fieldName, defaultValue)
            value = defaultValue;
            if ~isstruct(data) || ~isfield(data, fieldName), return; end
            raw = data.(fieldName);
            if (isnumeric(raw) || islogical(raw)) && isscalar(raw) && isfinite(raw)
                value = double(raw);
            elseif ischar(raw) || (isstring(raw) && isscalar(raw))
                parsed = str2double(raw);
                if isfinite(parsed), value = parsed; end
            end
        end

        function value = safeLogical(~, data, fieldName, defaultValue)
            value = defaultValue;
            if ~isstruct(data) || ~isfield(data, fieldName), return; end
            raw = data.(fieldName);
            if (islogical(raw) || isnumeric(raw)) && isscalar(raw)
                value = logical(raw);
            elseif ischar(raw) || (isstring(raw) && isscalar(raw))
                value = ismember(lower(strtrim(char(raw))), {'true', '1', 'yes', 'on'});
            end
        end

        function bytes = estimateSerializedBytes(~, elementCount)
            bytes = double(elementCount) * 20;
        end

        function indices = plotColumnIndices(app, nChannels)
            step = max(1, ceil(nChannels / app.MaxPlotChannels));
            indices = unique([1:step:nChannels, nChannels]);
        end

        function outputName = suggestName(~, existingNames, baseName)
            outputName = baseName;
            suffix = 1;
            while any(strcmp(existingNames, outputName))
                outputName = sprintf('%s_%d', baseName, suffix);
                suffix = suffix + 1;
            end
        end
    end

    methods (Access = public)
        function setInputData(app, inputData)
            % SETINPUTDATA Validate and load a numeric matrix or input struct.
            %
            %   setInputData(app, inputData) replaces the current data and
            %   resets the applied result. See the class help for accepted
            %   fields and aliases.
            normalized = normalizeInput(app, inputData, 'inputData', [], [], '');
            loadDataIntoState(app, normalized);
            payload = buildDataLoadedPayload(app, sprintf('Data loaded (%d x %d).', ...
                size(normalized.spectra, 1), size(normalized.spectra, 2)));
            sendResponse(app, 'dataLoaded', payload);
        end

        function data = getData(app)
            % GETDATA Return the corrected output struct, or [] before Apply.
            data = app.ProcessedData;
        end

        function waitForOrchestrator(app)
            % WAITFORORCHESTRATOR Block until the UI completion action.
            if app.IsClosed || isempty(app.UIFigure) || ~isvalid(app.UIFigure)
                return;
            end
            app.IsWaiting = true;
            if app.NextClicked
                app.IsWaiting = false;
                return;
            end
            while ~app.IsClosed && ~app.NextClicked
                uiwait(app.UIFigure);
            end
            app.IsWaiting = false;
        end
    end
end
