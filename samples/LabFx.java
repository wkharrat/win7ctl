import javafx.application.Application;
import javafx.scene.Scene;
import javafx.scene.control.*;
import javafx.scene.layout.VBox;
import javafx.stage.Stage;
import java.nio.file.*;

/** WIN7-AUTOMATION-LAB-001 JavaFX probe: a text field + button that writes the text to a file. */
public class LabFx extends Application {
  public void start(Stage st) {
    TextField tf = new TextField(); tf.setId("champ");
    Label out = new Label("prêt");
    Button b = new Button("Enregistrer");
    b.setOnAction(e -> {
      try {
        Files.write(Paths.get(getParameters().getRaw().get(0)), tf.getText().getBytes("UTF-8"));
        out.setText("enregistré: " + tf.getText());
      } catch (Exception ex) { out.setText("erreur " + ex); }
    });
    VBox v = new VBox(10, new Label("LabFx WIN7-AUTOMATION-LAB-001"), tf, b, out);
    v.setStyle("-fx-padding: 20; -fx-font-size: 16");
    st.setTitle("LabFx"); st.setScene(new Scene(v, 420, 220)); st.setX(100); st.setY(100); st.show();
  }
  public static void main(String[] a) { launch(a); }
}
