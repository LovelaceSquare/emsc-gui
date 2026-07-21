classdef EMSCCorrector
% EMSCCORRECTOR Numerically stable Extended Multiplicative Scatter Correction.
%
%   This class corrects all rows of a spectral matrix against one reference.
%   It is used by the EMSC app but can also be called directly.
%
%   MODEL:
%       y = b * reference + c0 + c1*x + ... + cp*x^p + residual
%       corrected = (y - (c0 + c1*x + ... + cp*x^p)) / b
%
%   The x-axis is scaled to [-1, 1] before fitting. Orders 0 through 6 are
%   supported. Inputs must be real and finite; the reference and x-axis must
%   each contain one value per data column.
%
%   SEE ALSO: EMSC
%
%   Author: Lovelace's Square
%   License: MIT

    methods (Access = public)
        function [corrected, diagnostics] = correct(~, data, reference, polyOrder, xAxis)
        % CORRECT Apply EMSC to a samples-by-channels matrix.
        %
        %   corrected = correct(data, reference, polyOrder)
        %   corrected = correct(data, reference, polyOrder, xAxis)
        %   [corrected, diagnostics] = correct(...)
        %
        %   INPUTS:
        %       data       Real finite matrix [nSamples x nChannels].
        %       reference  Real finite vector with nChannels values.
        %       polyOrder  Integer from 0 through 6.
        %       xAxis      Optional strictly monotonic vector. Defaults to
        %                  1:nChannels.
        %
        %   OUTPUTS:
        %       corrected  Corrected matrix with the same size as data.
        %       diagnostics Fitted multipliers, nuisance coefficients, rank,
%                   condition estimate, and scaled axis.
            if ~isnumeric(data) || isempty(data) || ~ismatrix(data) || ...
                    ~isreal(data) || any(~isfinite(data(:)))
                error('EMSC:InvalidData', ...
                    'Data must be a nonempty, real, finite numeric matrix.');
            end
            if ~isnumeric(reference) || isempty(reference) || ...
                    ~isvector(reference) || ~isreal(reference) || ...
                    any(~isfinite(reference(:)))
                error('EMSC:InvalidReference', ...
                    'Reference must be a nonempty, real, finite numeric vector.');
            end
            if nargin < 5 || isempty(xAxis)
                xAxis = 1:size(data, 2);
            end
            if ~isnumeric(xAxis) || ~isvector(xAxis) || ~isreal(xAxis) || ...
                    any(~isfinite(xAxis(:)))
                error('EMSC:InvalidAxis', ...
                    'The x-axis must be a real, finite numeric vector.');
            end

            data = double(data);
            reference = double(reference(:));
            xAxis = double(xAxis(:));
            [nSamples, nChannels] = size(data);

            if ~isnumeric(polyOrder) || ~isscalar(polyOrder) || ~isfinite(polyOrder) || ...
                    polyOrder < 0 || fix(polyOrder) ~= polyOrder || polyOrder > 6
                error('EMSC:InvalidPolyOrder', ...
                    'Polynomial order must be an integer between 0 and 6.');
            end
            nTerms = polyOrder + 2;

            if numel(reference) ~= nChannels
                error('EMSC:ReferenceLength', ...
                    'Reference length (%d) does not match the data width (%d).', ...
                    numel(reference), nChannels);
            end
            if numel(xAxis) ~= nChannels
                error('EMSC:AxisLength', ...
                    'X-axis length (%d) does not match the data width (%d).', ...
                    numel(xAxis), nChannels);
            end
            if nChannels < nTerms
                error('EMSC:TooFewChannels', ...
                    'Polynomial order %d requires at least %d channels.', ...
                    polyOrder, nTerms);
            end
            if any(~isfinite(data(:))) || any(~isfinite(reference)) || any(~isfinite(xAxis))
                error('EMSC:NonFiniteInput', 'Data, reference, and x-axis must be finite.');
            end

            axisDifferences = diff(xAxis);
            if ~(all(axisDifferences > 0) || all(axisDifferences < 0))
                error('EMSC:InvalidAxis', ...
                    'The x-axis must be strictly monotonic with no duplicate values.');
            end
            xRange = max(xAxis) - min(xAxis);
            if ~(isfinite(xRange) && xRange > 0)
                error('EMSC:InvalidAxis', 'The x-axis must span more than one distinct value.');
            end
            x = 2 * (xAxis - min(xAxis)) / xRange - 1;

            polynomial = ones(nChannels, polyOrder + 1);
            for degree = 1:polyOrder
                polynomial(:, degree + 1) = x.^degree;
            end
            design = [reference, polynomial];

            columnScale = vecnorm(design, 2, 1);
            if any(~isfinite(columnScale) | columnScale == 0)
                error('EMSC:RankDeficientDesign', ...
                    'The EMSC design contains a zero or non-finite term norm.');
            end
            scaledDesign = design ./ columnScale;

            singularValues = svd(scaledDesign, 'econ');
            rankTolerance = max(size(scaledDesign)) * eps(max(1, singularValues(1)));
            numericalRank = sum(singularValues > rankTolerance);
            if numericalRank < nTerms
                error('EMSC:RankDeficientDesign', ...
                    ['The reference is not independent of the polynomial nuisance terms ' ...
                     '(design rank %d of %d).'], numericalRank, nTerms);
            end

            % Backslash uses a QR solve here; no normal equations are formed.
            scaledCoefficients = scaledDesign \ data.';
            coefficients = scaledCoefficients ./ columnScale(:);
            multiplicative = coefficients(1, :);
            multiplierTolerance = sqrt(eps) * max(1, abs(multiplicative));
            invalidMultipliers = ~isfinite(multiplicative) | ...
                abs(multiplicative) <= multiplierTolerance;
            if any(invalidMultipliers)
                firstInvalid = find(invalidMultipliers, 1, 'first');
                error('EMSC:InvalidMultiplier', ...
                    'Spectrum %d has a zero or unstable multiplicative coefficient.', ...
                    firstInvalid);
            end

            nuisance = polynomial * coefficients(2:end, :);
            corrected = ((data.' - nuisance) ./ multiplicative).';

            diagnostics = struct();
            diagnostics.multiplicativeCoefficients = multiplicative(:);
            diagnostics.nuisanceCoefficients = coefficients(2:end, :).';
            diagnostics.designRank = numericalRank;
            diagnostics.designTerms = nTerms;
            diagnostics.conditionEstimate = singularValues(1) / singularValues(end);
            diagnostics.scaledXAxis = x.';
            diagnostics.nSamples = nSamples;
            diagnostics.nChannels = nChannels;
        end
    end
end
