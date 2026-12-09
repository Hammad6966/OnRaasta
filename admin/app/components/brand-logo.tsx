import Image from 'next/image';
import logo from '../icon.png';

export function BrandLogo({ size = 40 }: { size?: number }) {
  return (
    <Image
      src={logo}
      alt=""
      width={size}
      height={size}
      className="shrink-0 object-contain"
    />
  );
}
