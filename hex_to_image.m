
clc; clear; close all;

%% 1. PARAMETERS
W = 64;                         % later: 720
H = 64;                         % later: 576
input_png = 'fpga_input.png';   % written by image_to_hex.m (exactly what the FPGA received)

%% 2. READ FPGA OUTPUT
R = read_hex('R_out.hex');
G = read_hex('G_out.hex');
B = read_hex('B_out.hex');
n = numel(R);
fprintf('FPGA output pixels: R=%d G=%d B=%d\n', numel(R), numel(G), numel(B));
assert(numel(G) == n && numel(B) == n, 'R/G/B files have different lengths.');

if n == W*H
    mode = 'full';      OUT_W = W;     OUT_H = H;
elseif n == (W-2)*(H-2)
    mode = 'interior';  OUT_W = W-2;   OUT_H = H-2;
else
    error('Unexpected pixel count %d (expected %d for full frame or %d for interior).', ...
          n, W*H, (W-2)*(H-2));
end
fprintf('Mode: %s (%dx%d output pixels)\n', mode, OUT_W, OUT_H);

%% 3. RESHAPE (row-major stream -> image)
Rm = reshape(R, [OUT_W OUT_H]).';
Gm = reshape(G, [OUT_W OUT_H]).';
Bm = reshape(B, [OUT_W OUT_H]).';
out_rgb = cat(3, Rm, Gm, Bm);

%% 4. ORIGINAL + RECONSTRUCTION
original = imread("D:\fall27\fpga\retinex_input_64x64.png");
if size(original,3) == 1, original = cat(3, original, original, original); end
assert(size(original,1) == H && size(original,2) == W, ...
       '%s must be %dx%d.', input_png, W, H);

if strcmp(mode, 'full')
    enhanced_image = out_rgb;
    region_rows = 1:H;     region_cols = 1:W;
else
    enhanced_image = original;                       % keep the 1-pixel border
    enhanced_image(2:H-1, 2:W-1, :) = out_rgb;
    region_rows = 2:H-1;   region_cols = 2:W-1;
end
imwrite(enhanced_image, 'enhanced_output.png');
fprintf('Saved enhanced_output.png (%dx%d)\n', size(enhanced_image,2), size(enhanced_image,1));

%% 5. OBJECTIVE MEASUREMENTS (same pixels in both images)
A  = double(original(region_rows, region_cols, :));
Be = double(enhanced_image(region_rows, region_cols, :));
m  = compute_metrics(A, Be);

fprintf('\n%-48s %10s %10s\n', 'metric', 'input', 'enhanced');
fprintf('%-48s %10.3f %10.3f\n', 'mean intensity (RGB)',             m.meanA,    m.meanB);
fprintf('%-48s %10.3f %10.3f\n', 'mean luma',                        m.lumaA,    m.lumaB);
fprintf('%-48s %10.3f %10.3f\n', 'dark-region mean V (V<40 in input)', m.darkA,  m.darkB);
fprintf('%-48s %10.3f %10.3f\n', 'pixels with V<40 (%)',             m.dark_pctA, m.dark_pctB);
fprintf('%-48s %10.3f %10.3f\n', 'luma std (contrast)',              m.stdA,     m.stdB);
fprintf('%-48s %10.3f %10.3f\n', 'luma entropy (bits)',              m.entA,     m.entB);
fprintf('%-48s %10.3f %10.3f\n', 'gradient score',                   m.gradA,    m.gradB);
fprintf('%-48s %10.3f %10.3f\n', 'gradient / mean luma',             m.gradA/m.lumaA, m.gradB/m.lumaB);
fprintf('%-48s %10.3f %10.3f\n', 'clipped at 255 (% of values)',     m.clipA,    m.clipB);
fprintf('%-48s %10s %10.3f\n',   'bright (V>=200) mean |change|',    '-',        m.bright_change);
fprintf('%-48s %10s %10.4f\n',   'chromaticity error (V>=16)',       '-',        m.chroma_err);
fprintf('%-48s %10s %10.3f\n',   'MAE vs input',                      '-',        m.mae);
fprintf('%-48s %10s %10.3f\n',   'unchanged values (%)',              '-',        m.unchanged_pct);

channel_names = {'Red', 'Green', 'Blue'};
for c = 1:3
    d = abs(Be(:,:,c) - A(:,:,c));
    fprintf('%-6s MAE %.3f | mean %.2f -> %.2f | clipped@255 %.3f%% -> %.3f%%\n', ...
        channel_names{c}, mean(d(:)), mean(reshape(A(:,:,c),[],1)), mean(reshape(Be(:,:,c),[],1)), ...
        100*mean(reshape(A(:,:,c) >= 255,[],1)), 100*mean(reshape(Be(:,:,c) >= 255,[],1)));
end

%% 6. OPTIONAL: GAIN / WEIGHT / ILLUMINATION MAPS FROM THE DEBUG FILES
have_dbg = isfile('gain_out.hex') && isfile('weight_out.hex') && isfile('illum_out.hex');
if have_dbg
    gain_map = reshape(read_hex('gain_out.hex', 12), [OUT_W OUT_H]).' / 256;   % Q8 -> real
    w_map    = reshape(read_hex('weight_out.hex'),   [OUT_W OUT_H]).';
    fm_map   = reshape(read_hex('illum_out.hex'),    [OUT_W OUT_H]).';
    Vin = max(double(original(region_rows, region_cols, :)), [], 3);
    dk  = Vin >= 8 & Vin < 60;
    fprintf('\nApplied gain  : min %.2f  mean %.2f  max %.2f   (1.00 = no change)\n', ...
            min(gain_map(:)), mean(gain_map(:)), max(gain_map(:)));
    fprintf('Gain on dark pixels (8<=V<60): mean %.2f\n', mean(gain_map(dk)));
    fprintf('Pixels with gain > 1.10: %.1f %%\n', 100*mean(gain_map(:) > 1.10));
end

%% 7. FIGURES
k = 8;                                                % enlarge for viewing
big = @(x) repelem(x, k, k, 1);

figure(1);
subplot(1,2,1); image(big(original));       axis image off; title('Original low-light input');
subplot(1,2,2); image(big(enhanced_image)); axis image off; title('FPGA Retinex output');

figure(2);
D = min(abs(Be - A) * 4, 255);
subplot(1,2,1); image(uint8(big(D)));      axis image off; title('|Enhanced - Original| x4');
subplot(1,2,2); histogram_pair(A, Be);

if have_dbg
    figure(3);
    subplot(1,3,1); imagesc(gain_map); axis image off; colorbar; title('Applied gain');
    subplot(1,3,2); imagesc(w_map);    axis image off; colorbar; title('Edge weight w');
    subplot(1,3,3); imagesc(fm_map);   axis image off; colorbar; title('Illumination Fm');
end

comparison = [repelem(original, 4, 4, 1), repelem(enhanced_image, 4, 4, 1)];
imwrite(comparison, 'comparison.png');
fprintf('\nSaved comparison.png (original | enhanced)\n');

%% ====================== LOCAL FUNCTIONS (must be at end of script) ======================
function data = read_hex(filename, bits)
    if nargin < 2, bits = 8; end
    if ~isfile(filename)
        error('Cannot find %s. Check the MATLAB Current Folder.', filename);
    end
    fid = fopen(filename, 'r');
    if fid == -1, error('Cannot open file: %s', filename); end
    c = textscan(fid, '%s');
    fclose(fid);
    data = hex2dec(c{1});
    if any(isnan(data))
        error('%s contains non-hex values (X/Z from an unreset signal?).', filename);
    end
    if any(data < 0) || any(data > 2^bits - 1)
        error('Value out of range in %s.', filename);
    end
    data = double(data);
    if bits == 8, data = uint8(data); end
end

function m = compute_metrics(A, B)
    % A, B : HxWx3 double, same pixels
    gray = @(X) 0.299*X(:,:,1) + 0.587*X(:,:,2) + 0.114*X(:,:,3);
    GA = gray(A);  GB = gray(B);
    LA = max(A, [], 3);  LB = max(B, [], 3);

    m.meanA = mean(A(:));  m.meanB = mean(B(:));
    m.lumaA = mean(GA(:)); m.lumaB = mean(GB(:));
    dark = LA < 40;
    m.darkA = mean(LA(dark));  m.darkB = mean(LB(dark));
    m.dark_pctA = 100*mean(LA(:) < 40);  m.dark_pctB = 100*mean(LB(:) < 40);
    m.stdA = std(GA(:));  m.stdB = std(GB(:));
    m.entA = entropy_bits(GA);  m.entB = entropy_bits(GB);
    m.gradA = grad_score(GA);   m.gradB = grad_score(GB);
    m.clipA = 100*mean(A(:) >= 255);  m.clipB = 100*mean(B(:) >= 255);
    bright = LA >= 200;
    bright3 = repmat(bright, [1 1 3]);
    if any(bright(:)), m.bright_change = mean(abs(B(bright3) - A(bright3))); else, m.bright_change = 0; end
    vm = LA >= 16;
    Ar = reshape(A, [], 3);  Br = reshape(B, [], 3);
    vmv = vm(:);
    cA = bsxfun(@rdivide, Ar(vmv,:), LA(vmv));
    cB = bsxfun(@rdivide, Br(vmv,:), max(LB(vmv), 1));
    m.chroma_err = mean(abs(cA(:) - cB(:)));
    m.mae = mean(abs(A(:) - B(:)));
    m.unchanged_pct = 100*mean(A(:) == B(:));
end

function g = grad_score(G)
    gx = abs(diff(G, 1, 2));  gy = abs(diff(G, 1, 1));
    g = (mean(gx(:)) + mean(gy(:))) / 2;
end

function e = entropy_bits(G)
    p = accumarray(floor(G(:)) + 1, 1, [256 1]) / numel(G);
    p = p(p > 0);
    e = -sum(p .* log2(p));
end

function histogram_pair(A, B)
    GA = 0.299*A(:,:,1) + 0.587*A(:,:,2) + 0.114*A(:,:,3);
    GB = 0.299*B(:,:,1) + 0.587*B(:,:,2) + 0.114*B(:,:,3);
    ca = accumarray(floor(GA(:)) + 1, 1, [256 1]);
    cb = accumarray(floor(GB(:)) + 1, 1, [256 1]);
    plot(0:255, ca, 'b', 0:255, cb, 'r'); grid on;
    legend('input', 'enhanced'); xlabel('luma'); ylabel('pixel count'); title('Luma histogram');
end
