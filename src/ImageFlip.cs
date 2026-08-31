using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace ExplorerImageFlip
{
    internal enum FlipDirection
    {
        Horizontal,
        Vertical
    }

    internal static class Program
    {
        private const uint ShcneUpdateItem = 0x00002000;
        private const uint ShcnfPathW = 0x0005;

        [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
        private static extern void SHChangeNotify(uint eventId, uint flags, string item1, IntPtr item2);

        [STAThread]
        private static int Main(string[] args)
        {
            bool quiet = false;
            FlipDirection direction;
            var files = new List<string>();

            if (!TryParseArguments(args, ref quiet, out direction, files))
            {
                if (!quiet)
                {
                    MessageBox.Show(
                        "用法：ImageFlip.exe --horizontal|--vertical [--quiet] 图片路径...",
                        "资源管理器图像翻转",
                        MessageBoxButton.OK,
                        MessageBoxImage.Information);
                }
                return 1;
            }

            var errors = new List<string>();
            var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string argument in files)
            {
                string path;
                try
                {
                    path = Path.GetFullPath(argument);
                }
                catch (Exception ex)
                {
                    errors.Add(argument + "\r\n  路径无效：" + ex.Message);
                    continue;
                }

                if (!seen.Add(path))
                {
                    continue;
                }

                try
                {
                    FlipFile(path, direction);
                    SHChangeNotify(ShcneUpdateItem, ShcnfPathW, path, IntPtr.Zero);
                }
                catch (Exception ex)
                {
                    errors.Add(path + "\r\n  " + FriendlyMessage(ex));
                }
            }

            if (errors.Count == 0)
            {
                return 0;
            }

            string logPath = WriteErrorLog(errors);
            if (!quiet)
            {
                string summary = "有 " + errors.Count + " 个文件未能翻转。\r\n\r\n" +
                                 FirstLines(errors, 4);
                if (!String.IsNullOrEmpty(logPath))
                {
                    summary += "\r\n\r\n详细记录：" + logPath;
                }
                MessageBox.Show(summary, "资源管理器图像翻转", MessageBoxButton.OK, MessageBoxImage.Warning);
            }
            return 2;
        }

        private static bool TryParseArguments(
            string[] args,
            ref bool quiet,
            out FlipDirection direction,
            List<string> files)
        {
            direction = FlipDirection.Horizontal;
            bool hasDirection = false;

            foreach (string arg in args)
            {
                if (String.Equals(arg, "--quiet", StringComparison.OrdinalIgnoreCase))
                {
                    quiet = true;
                }
                else if (String.Equals(arg, "--horizontal", StringComparison.OrdinalIgnoreCase))
                {
                    direction = FlipDirection.Horizontal;
                    hasDirection = true;
                }
                else if (String.Equals(arg, "--vertical", StringComparison.OrdinalIgnoreCase))
                {
                    direction = FlipDirection.Vertical;
                    hasDirection = true;
                }
                else if (!String.IsNullOrWhiteSpace(arg))
                {
                    files.Add(arg);
                }
            }

            return hasDirection && files.Count > 0;
        }

        private static void FlipFile(string path, FlipDirection direction)
        {
            if (!File.Exists(path))
            {
                throw new FileNotFoundException("文件不存在。", path);
            }

            FileAttributes attributes = File.GetAttributes(path);
            if ((attributes & FileAttributes.ReadOnly) != 0)
            {
                throw new UnauthorizedAccessException("文件是只读的，请先取消“只读”属性。 ");
            }

            DateTime creationTime = File.GetCreationTimeUtc(path);
            DateTime lastWriteTime = File.GetLastWriteTimeUtc(path);
            DateTime lastAccessTime = File.GetLastAccessTimeUtc(path);
            BitmapDecoder decoder;

            using (var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read))
            {
                decoder = BitmapDecoder.Create(
                    input,
                    BitmapCreateOptions.PreservePixelFormat,
                    BitmapCacheOption.OnLoad);
            }

            if (decoder.Frames.Count == 0)
            {
                throw new InvalidDataException("图像中没有可处理的画面。 ");
            }

            string directory = Path.GetDirectoryName(path);
            string tempPath = Path.Combine(
                directory,
                "." + Path.GetFileName(path) + ".imageflip-" + Guid.NewGuid().ToString("N") + ".tmp");

            try
            {
                try
                {
                    EncodeFlipped(decoder, direction, tempPath, true);
                }
                catch
                {
                    DeleteIfExists(tempPath);
                    EncodeFlipped(decoder, direction, tempPath, false);
                }

                CommitReplacement(tempPath, path);
                File.SetCreationTimeUtc(path, creationTime);
                File.SetLastWriteTimeUtc(path, lastWriteTime);
                File.SetLastAccessTimeUtc(path, lastAccessTime);
                File.SetAttributes(path, attributes);
            }
            finally
            {
                DeleteIfExists(tempPath);
            }
        }

        private static void EncodeFlipped(
            BitmapDecoder decoder,
            FlipDirection direction,
            string tempPath,
            bool preserveMetadata)
        {
            BitmapEncoder encoder = BitmapEncoder.Create(decoder.CodecInfo.ContainerFormat);
            var jpegEncoder = encoder as JpegBitmapEncoder;
            if (jpegEncoder != null)
            {
                jpegEncoder.QualityLevel = 100;
            }

            foreach (BitmapFrame frame in decoder.Frames)
            {
                ushort orientation = ReadOrientation(frame.Metadata as BitmapMetadata);
                BitmapSource flipped = CreateFlippedBitmap(frame, direction, orientation);
                BitmapMetadata metadata = preserveMetadata
                    ? CloneAndNormalizeMetadata(frame.Metadata as BitmapMetadata)
                    : null;

                encoder.Frames.Add(BitmapFrame.Create(
                    flipped,
                    null,
                    metadata,
                    preserveMetadata ? frame.ColorContexts : null));
            }

            using (var output = new FileStream(tempPath, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                encoder.Save(output);
                output.Flush(true);
            }
        }

        private static BitmapSource CreateFlippedBitmap(
            BitmapSource source,
            FlipDirection direction,
            ushort orientation)
        {
            var converted = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0.0);
            int sourceWidth = converted.PixelWidth;
            int sourceHeight = converted.PixelHeight;
            int sourceStride = checked(sourceWidth * 4);
            var sourcePixels = new byte[checked(sourceStride * sourceHeight)];
            converted.CopyPixels(sourcePixels, sourceStride, 0);

            bool swapsAxes = orientation >= 5 && orientation <= 8;
            int outputWidth = swapsAxes ? sourceHeight : sourceWidth;
            int outputHeight = swapsAxes ? sourceWidth : sourceHeight;
            int outputStride = checked(outputWidth * 4);
            var outputPixels = new byte[checked(outputStride * outputHeight)];

            for (int y = 0; y < outputHeight; y++)
            {
                for (int x = 0; x < outputWidth; x++)
                {
                    int normalizedX = direction == FlipDirection.Horizontal ? outputWidth - 1 - x : x;
                    int normalizedY = direction == FlipDirection.Vertical ? outputHeight - 1 - y : y;
                    int sourceX;
                    int sourceY;
                    MapOrientedToSource(
                        normalizedX,
                        normalizedY,
                        sourceWidth,
                        sourceHeight,
                        orientation,
                        out sourceX,
                        out sourceY);

                    int sourceOffset = sourceY * sourceStride + sourceX * 4;
                    int outputOffset = y * outputStride + x * 4;
                    outputPixels[outputOffset] = sourcePixels[sourceOffset];
                    outputPixels[outputOffset + 1] = sourcePixels[sourceOffset + 1];
                    outputPixels[outputOffset + 2] = sourcePixels[sourceOffset + 2];
                    outputPixels[outputOffset + 3] = sourcePixels[sourceOffset + 3];
                }
            }

            BitmapSource result = BitmapSource.Create(
                outputWidth,
                outputHeight,
                source.DpiX,
                source.DpiY,
                PixelFormats.Bgra32,
                null,
                outputPixels,
                outputStride);
            result.Freeze();
            return result;
        }

        private static void MapOrientedToSource(
            int x,
            int y,
            int width,
            int height,
            ushort orientation,
            out int sourceX,
            out int sourceY)
        {
            switch (orientation)
            {
                case 2:
                    sourceX = width - 1 - x;
                    sourceY = y;
                    break;
                case 3:
                    sourceX = width - 1 - x;
                    sourceY = height - 1 - y;
                    break;
                case 4:
                    sourceX = x;
                    sourceY = height - 1 - y;
                    break;
                case 5:
                    sourceX = y;
                    sourceY = x;
                    break;
                case 6:
                    sourceX = y;
                    sourceY = height - 1 - x;
                    break;
                case 7:
                    sourceX = width - 1 - y;
                    sourceY = height - 1 - x;
                    break;
                case 8:
                    sourceX = width - 1 - y;
                    sourceY = x;
                    break;
                default:
                    sourceX = x;
                    sourceY = y;
                    break;
            }
        }

        private static ushort ReadOrientation(BitmapMetadata metadata)
        {
            if (metadata == null)
            {
                return 1;
            }

            string[] queries =
            {
                "/app1/ifd/{ushort=274}",
                "/ifd/{ushort=274}"
            };

            foreach (string query in queries)
            {
                try
                {
                    object value = metadata.GetQuery(query);
                    if (value != null)
                    {
                        int orientation = Convert.ToInt32(value);
                        if (orientation >= 1 && orientation <= 8)
                        {
                            return (ushort)orientation;
                        }
                    }
                }
                catch
                {
                }
            }
            return 1;
        }

        private static BitmapMetadata CloneAndNormalizeMetadata(BitmapMetadata source)
        {
            if (source == null)
            {
                return null;
            }

            BitmapMetadata metadata = source.Clone() as BitmapMetadata;
            if (metadata == null)
            {
                return null;
            }

            string[] queries =
            {
                "/app1/ifd/{ushort=274}",
                "/ifd/{ushort=274}"
            };
            foreach (string query in queries)
            {
                try
                {
                    if (metadata.ContainsQuery(query))
                    {
                        metadata.SetQuery(query, (ushort)1);
                    }
                }
                catch
                {
                }
            }
            return metadata;
        }

        private static void CommitReplacement(string tempPath, string destinationPath)
        {
            try
            {
                File.Replace(tempPath, destinationPath, null, true);
                return;
            }
            catch (PlatformNotSupportedException)
            {
            }
            catch (IOException)
            {
            }

            string backupPath = tempPath + ".original";
            File.Move(destinationPath, backupPath);
            try
            {
                File.Move(tempPath, destinationPath);
                File.Delete(backupPath);
            }
            catch
            {
                if (!File.Exists(destinationPath) && File.Exists(backupPath))
                {
                    File.Move(backupPath, destinationPath);
                }
                throw;
            }
            finally
            {
                DeleteIfExists(backupPath);
            }
        }

        private static void DeleteIfExists(string path)
        {
            try
            {
                if (File.Exists(path))
                {
                    File.Delete(path);
                }
            }
            catch
            {
            }
        }

        private static string FriendlyMessage(Exception exception)
        {
            if (exception is UnauthorizedAccessException)
            {
                return "没有写入权限，或文件正被其他程序占用。";
            }
            if (exception is NotSupportedException)
            {
                return "Windows 没有找到可用于保存此格式的图像编码器。";
            }
            return exception.Message;
        }

        private static string WriteErrorLog(IList<string> errors)
        {
            try
            {
                string directory = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "ExplorerImageFlip");
                Directory.CreateDirectory(directory);
                string path = Path.Combine(directory, "last-error.log");
                var text = new StringBuilder();
                text.AppendLine(DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss"));
                text.AppendLine();
                foreach (string error in errors)
                {
                    text.AppendLine(error);
                    text.AppendLine();
                }
                File.WriteAllText(path, text.ToString(), Encoding.UTF8);
                return path;
            }
            catch
            {
                return String.Empty;
            }
        }

        private static string FirstLines(IList<string> errors, int maximum)
        {
            var result = new StringBuilder();
            int count = Math.Min(errors.Count, maximum);
            for (int i = 0; i < count; i++)
            {
                if (i > 0)
                {
                    result.AppendLine();
                }
                result.Append(errors[i]);
            }
            if (errors.Count > maximum)
            {
                result.AppendLine();
                result.Append("……其余 " + (errors.Count - maximum) + " 个请查看日志。");
            }
            return result.ToString();
        }
    }
}
