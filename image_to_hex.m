
clc;
clear;
close all;

%% PARAMETERS
W = 64;
H = 64;

input_file = 'D:\fall27\fpga\retinex_input_64x64.png';

%% READ IMAGE
img = imread(input_file);

%% Convert grayscale to RGB
if size(img,3) == 1
    img = cat(3,img,img,img);
end

%% Check image dimensions
if size(img,1) ~= H || size(img,2) ~= W
    error('Input must be exactly 64x64. Actual size: %dx%d', ...
          size(img,2), size(img,1));
end

%% Ensure 8-bit RGB
img = uint8(img);

%% Separate RGB channels
R = img(:,:,1);
G = img(:,:,2);
B = img(:,:,3);

%% Convert to row-major vectors
R_vec = reshape(R.',[],1);
G_vec = reshape(G.',[],1);
B_vec = reshape(B.',[],1);

%% Write HEX files
write_hex('R.hex',R_vec);
write_hex('G.hex',G_vec);
write_hex('B.hex',B_vec);

%% Save exact FPGA input image
i

%% HEX writer
function write_hex(filename,data)
    fid = fopen(filename,'w');

    if fid == -1
        error('Cannot create file: %s',filename);
    end

    for k = 1:length(data)
        fprintf(fid,'%02X\n',data(k));
    end

    fclose(fid);
end
