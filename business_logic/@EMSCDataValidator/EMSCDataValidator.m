classdef EMSCDataValidator
% EMSCDataValidator Validation utilities scoped to the EMSC module.
%
%   The validator keeps GUI input checks separate from EMSCCorrector. Each
%   method returns [valid, message] and does not modify the supplied data.

    methods (Access = public)
        function [valid, message] = validateData(~, data)
        % VALIDATEDATA Check a real finite samples-by-channels matrix.
            valid = false;
            message = '';

            if isempty(data)
                message = 'Spectral data is empty.';
            elseif ~isnumeric(data) || ~ismatrix(data)
                message = 'Spectral data must be a numeric 2-D matrix.';
            elseif ~isreal(data)
                message = 'Spectral data must be real-valued.';
            elseif size(data, 1) < 1 || size(data, 2) < 4
                message = 'Spectral data must contain at least one spectrum and four channels.';
            elseif any(~isfinite(data(:)))
                message = 'Spectral data contains NaN or Inf values.';
            else
                valid = true;
            end
        end

        function [valid, message] = validateWavelength(~, wavelength, nChannels)
        % VALIDATEWAVELENGTH Check a finite strictly monotonic x-axis.
            valid = false;
            message = '';

            if ~isnumeric(wavelength) || ~isvector(wavelength) || isempty(wavelength)
                message = 'The x-axis must be a non-empty numeric vector.';
                return;
            end
            if ~isreal(wavelength) || any(~isfinite(wavelength(:)))
                message = 'The x-axis must contain finite real values.';
                return;
            end
            if numel(wavelength) ~= nChannels
                message = sprintf('The x-axis must contain exactly %d values.', nChannels);
                return;
            end

            differences = diff(double(wavelength(:)));
            if ~(all(differences > 0) || all(differences < 0))
                message = 'The x-axis must be strictly monotonic with no duplicate values.';
                return;
            end

            valid = true;
        end

        function [valid, message] = validateReference(~, reference, nChannels)
        % VALIDATEREFERENCE Check a custom reference length and values.
            valid = false;
            message = '';

            if ~isnumeric(reference) || ~isvector(reference) || isempty(reference)
                message = 'The custom reference must be a non-empty numeric vector.';
            elseif ~isreal(reference) || any(~isfinite(reference(:)))
                message = 'The custom reference must contain finite real values.';
            elseif numel(reference) ~= nChannels
                message = sprintf('The custom reference must contain exactly %d values.', nChannels);
            else
                valid = true;
            end
        end

        function [valid, message] = validatePolyOrder(~, polyOrder, nChannels)
            valid = false;
            message = '';

            if ~isnumeric(polyOrder) || ~isscalar(polyOrder) || ~isfinite(polyOrder)
                message = 'Polynomial order must be a finite numeric scalar.';
            elseif polyOrder < 0 || fix(polyOrder) ~= polyOrder
                message = 'Polynomial order must be a non-negative integer.';
            elseif polyOrder > 6
                message = 'Polynomial order must be between 0 and 6.';
            elseif nargin >= 3 && nChannels < polyOrder + 2
                message = sprintf(['Polynomial order %d needs at least %d channels ' ...
                    'for the reference and nuisance terms.'], polyOrder, polyOrder + 2);
            else
                valid = true;
            end
        end
    end
end
