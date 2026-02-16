import os
from PIL import Image

TARGET_SIZE = (2880, 1800) # Width, Height (16:10)
SOURCE_DIR = "/Users/jamesmassey/.gemini/antigravity/scratch/FilmDev/Screenshots"
OUTPUT_DIR = SOURCE_DIR # Same dir

def process_image(filename):
    # Only process PNGs and skip already processed ones
    if not filename.lower().endswith('.png') or filename.startswith('Mac_AppStore_'):
        return

    path = os.path.join(SOURCE_DIR, filename)
    try:
        img = Image.open(path)
        
        # Calculate scale to fit
        width, height = img.size
        
        # If image is already correct size, skip resizing but rename?
        # Just process everything to be sure.
        
        # Determine scale factor to fit inside TARGET_SIZE while maintaining aspect ratio
        scale_w = TARGET_SIZE[0] / width
        scale_h = TARGET_SIZE[1] / height
        scale = min(scale_w, scale_h)
        
        # Calculate new dimensions
        new_width = int(width * scale)
        new_height = int(height * scale)
        new_size = (new_width, new_height)
        
        # Resize image using high-quality resampling
        resized_img = img.resize(new_size, Image.Resampling.LANCZOS)
        
        # Create a new image with black background
        background = Image.new('RGB', TARGET_SIZE, (0, 0, 0))
        
        # Calculate position to center the resized image
        paste_x = (TARGET_SIZE[0] - new_width) // 2
        paste_y = (TARGET_SIZE[1] - new_height) // 2
        
        # Paste the resized image onto the background
        background.paste(resized_img, (paste_x, paste_y))
        
        # Save output
        output_filename = f"Mac_AppStore_{filename.replace(' ', '_')}"
        output_path = os.path.join(OUTPUT_DIR, output_filename)
        background.save(output_path)
        print(f"Processed: {filename} -> {output_filename}")
        
    except Exception as e:
        print(f"Error processing {filename}: {e}")

if __name__ == "__main__":
    print(f"Processing images in {SOURCE_DIR}...")
    files = [f for f in os.listdir(SOURCE_DIR) if os.path.isfile(os.path.join(SOURCE_DIR, f))]
    processed_count = 0
    for f in files:
        if f.lower().endswith('.png') and not f.startswith('Mac_AppStore_'):
            process_image(f)
            processed_count += 1
            
    if processed_count == 0:
        print("No screenshots found to process.")
    else:
        print(f"Successfully processed {processed_count} screenshots.")
