-- Add optional formatted size_label for rooms (e.g. "2,5 m²", "2,5 m × 8 m")
ALTER TABLE rooms
  ADD COLUMN IF NOT EXISTS size_label VARCHAR(60);
