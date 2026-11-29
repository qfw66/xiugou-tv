package android.view;

/** The desktop view host does not allocate an Android rendering surface. */
public class Surface {
    public boolean isValid() { return false; }
    public void release() {}
}
